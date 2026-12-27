#import "CrashCatcher.h"

#import <dlfcn.h>
#import <execinfo.h>
#import <fcntl.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <pthread.h>
#import <signal.h>
#import <stdatomic.h>
#import <sys/ucontext.h>
#import <time.h>
#import <unistd.h>

// A signal handler may only use what is safe while anything can be broken:
// no memory allocation, no Objective-C, no locks. Everything it needs is
// prepared here beforehand; it only walks the stack, looks up a table and
// writes to a file that is already open.

static const int kSignals[] = {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP};
enum { kSignalCount = sizeof(kSignals) / sizeof(kSignals[0]), kMaxImages = 4096, kMaxFrames = 64 };

typedef struct {
  uintptr_t start;
  uintptr_t end;
  const char *name;
} Image;

static Image sImages[kMaxImages];
static atomic_int sImageCount;
static struct sigaction sPrevious[kSignalCount];
static NSUncaughtExceptionHandler *sPreviousException;
static char sHeader[512];
static int sFile = -1;
static atomic_flag sWritten = ATOMIC_FLAG_INIT;
static const char *volatile sState = "start";
static time_t sStart;

static void put(const char *s) {
  if (s) (void)write(sFile, s, strlen(s));
}

static void putNumber(uint64_t n, int base) {
  char b[24];
  int i = sizeof(b);
  b[--i] = 0;
  do {
    b[--i] = "0123456789abcdef"[n % base];
    n /= base;
  } while (n && i > 0);
  put(b + i);
}

static void addImage(const struct mach_header *header, intptr_t slide) {
  if (header->magic != MH_MAGIC_64) return;
  const struct mach_header_64 *h = (const struct mach_header_64 *)header;
  const uint8_t *p = (const uint8_t *)(h + 1);
  uint64_t size = 0;
  for (uint32_t i = 0; i < h->ncmds; i++) {
    const struct load_command *c = (const struct load_command *)p;
    if (c->cmd == LC_SEGMENT_64) {
      const struct segment_command_64 *s = (const struct segment_command_64 *)p;
      if (strcmp(s->segname, SEG_TEXT) == 0) size = s->vmsize;
    }
    p += c->cmdsize;
  }
  int n = atomic_fetch_add(&sImageCount, 1);
  if (n >= kMaxImages) return;
  Dl_info info;
  const char *name = dladdr(header, &info) ? info.dli_fname : NULL;
  const char *slash = name ? strrchr(name, '/') : NULL;
  sImages[n].name = slash ? slash + 1 : (name ?: "?");
  // In this order a half-written entry matches nothing.
  sImages[n].start = (uintptr_t)h;
  sImages[n].end = (uintptr_t)h + size;
}

static const Image *imageOf(uintptr_t address) {
  int n = atomic_load(&sImageCount);
  if (n > kMaxImages) n = kMaxImages;
  for (int i = 0; i < n; i++) {
    if (address >= sImages[i].start && address < sImages[i].end) return &sImages[i];
  }
  return NULL;
}

/// "Flutter +0x1234": the offset in the file, which its symbols answer to.
static void putFrame(uintptr_t address) {
  const Image *image = imageOf(address);
  put(image ? image->name : "?");
  put(" +0x");
  putNumber(image ? address - image->start : address, 16);
  put("\n");
}

static void putUUID(const Image *image) {
  const struct mach_header_64 *h = (const struct mach_header_64 *)image->start;
  const uint8_t *p = (const uint8_t *)(h + 1);
  for (uint32_t i = 0; i < h->ncmds; i++) {
    const struct load_command *c = (const struct load_command *)p;
    if (c->cmd == LC_UUID) {
      const uint8_t *u = ((const struct uuid_command *)p)->uuid;
      put(image->name);
      put(" ");
      for (int k = 0; k < 16; k++) {
        if (u[k] < 16) put("0");
        putNumber(u[k], 16);
      }
      put("\n");
      return;
    }
    p += c->cmdsize;
  }
}

static void putStack(void *const *frames, int count) {
  const Image *seen[kMaxFrames];
  int seenCount = 0;
  put("stack:\n");
  for (int i = 0; i < count && i < kMaxFrames; i++) {
    uintptr_t a = (uintptr_t)frames[i] & 0x0000007fffffffffULL;
    putFrame(a);
    const Image *image = imageOf(a);
    BOOL known = image == NULL;
    for (int k = 0; k < seenCount && !known; k++) known = seen[k] == image;
    if (!known) seen[seenCount++] = image;
  }
  put("images:\n");
  for (int k = 0; k < seenCount; k++) putUUID(seen[k]);
}

static void putStart(const char *kind) {
  time_t now = time(NULL);
  put(sHeader);
  put("time: ");
  putNumber((uint64_t)now, 10);
  put("\nran for: ");
  putNumber((uint64_t)(now - sStart), 10);
  put(" s\nstate: ");
  put(sState);
  put(pthread_main_np() ? "\nthread: main\n" : "\nthread: other\n");
  put(kind);
}

static void onSignal(int number, siginfo_t *info, void *context) {
  if (sFile >= 0 && !atomic_flag_test_and_set(&sWritten)) {
    putStart("signal: ");
    putNumber((uint64_t)number, 10);
    put(" code ");
    putNumber((uint64_t)(info ? info->si_code : 0), 10);
    put(" address 0x");
    putNumber((uintptr_t)(info ? info->si_addr : 0), 16);
    put("\n");
#if defined(__arm64__)
    const ucontext_t *u = context;
    if (u && u->uc_mcontext) {
      put("pc: ");
      putFrame((uintptr_t)__darwin_arm_thread_state64_get_pc(u->uc_mcontext->__ss) & 0x0000007fffffffffULL);
      put("lr: ");
      putFrame((uintptr_t)__darwin_arm_thread_state64_get_lr(u->uc_mcontext->__ss) & 0x0000007fffffffffULL);
    }
#endif
    void *frames[kMaxFrames];
    putStack(frames, backtrace(frames, kMaxFrames));
    fsync(sFile);
  }
  // Back to whoever was there before. Returning runs the faulty instruction
  // again (abort() raises again), so the system sees the crash as always.
  for (int i = 0; i < kSignalCount; i++) sigaction(kSignals[i], &sPrevious[i], NULL);
}

static void onException(NSException *e) {
  if (sFile >= 0 && !atomic_flag_test_and_set(&sWritten)) {
    putStart("exception: ");
    put(e.name.UTF8String);
    put("\nreason: ");
    NSString *reason = e.reason ?: @"";
    put([reason substringToIndex:MIN(reason.length, (NSUInteger)500)].UTF8String);
    put("\n");
    NSArray<NSNumber *> *addresses = e.callStackReturnAddresses;
    void *frames[kMaxFrames];
    int n = (int)MIN(addresses.count, (NSUInteger)kMaxFrames);
    for (int i = 0; i < n; i++) frames[i] = (void *)addresses[i].unsignedLongValue;
    putStack(frames, n);
    fsync(sFile);
  }
  if (sPreviousException) sPreviousException(e);
}

void STRCrashCatcherSetState(const char *state) { sState = state; }

void STRCrashCatcherWriteSample(void) {
  putStart("sample\n");
  void *frames[kMaxFrames];
  putStack(frames, backtrace(frames, kMaxFrames));
}

void STRCrashCatcherInstall(NSString *path, NSString *header) {
  BOOL first = sFile < 0;
  int file = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (file < 0) return;
  if (!first) close(sFile);
  strlcpy(sHeader, header.UTF8String, sizeof(sHeader));
  sFile = file;
  if (!first) return;
  sStart = time(NULL);
  // The first backtrace() may load code; do that now, not in the handler.
  void *warm[2];
  (void)backtrace(warm, 2);
  _dyld_register_func_for_add_image(addImage);
  sPreviousException = NSGetUncaughtExceptionHandler();
  NSSetUncaughtExceptionHandler(onException);
  struct sigaction action = {0};
  action.sa_sigaction = onSignal;
  action.sa_flags = SA_SIGINFO;
  sigemptyset(&action.sa_mask);
  for (int i = 0; i < kSignalCount; i++) sigaction(kSignals[i], &action, &sPrevious[i]);
}
