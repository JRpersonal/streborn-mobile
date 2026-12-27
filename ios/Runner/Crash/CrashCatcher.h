#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Writes a short text about a crash to [path] while the app goes down, then
/// lets the system handle the crash as usual. Nothing leaves the device.
/// [header] is written in front (app version, system, device).
void STRCrashCatcherInstall(NSString *path, NSString *header);

/// What the app was doing, for the report. [state] has to be a string literal.
void STRCrashCatcherSetState(const char *state);

/// The report the handler would write for this thread now. For tests.
void STRCrashCatcherWriteSample(void);

NS_ASSUME_NONNULL_END
