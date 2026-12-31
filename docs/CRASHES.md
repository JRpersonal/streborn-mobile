# Reading a crash report

After a crash the app offers to mail a report. A line of its stack is
`image +0xoffset`; below the stack stands the build id of every image in it.

**iPhone, iPad, Mac.** The release run keeps the symbols as the artifact
`st-reborn-<build>-dSYMs` (90 days). On any machine with LLVM
(the Android NDK has it, under `toolchains/llvm/prebuilt/*/bin`), for the line
`Runner +0x1234`:

    llvm-symbolizer --obj=Runner.app.dSYM/Contents/Resources/DWARF/Runner \
      0x100001234

`Runner` starts at 0x100000000, so that is added to the offset; `App` and
`Flutter` start at 0 and take the offset as it is.

`Runner` is the app's own Swift code and the plugins, `App` the Dart code,
`Flutter` the engine. Images of iOS itself need no symbols to be useful: their
names say which part of the system it was. `reported by: system` marks a
report from MetricKit, for crashes the app could not see itself.

**Android.** A crash in Kotlin or Java carries its names already. For one in
`libapp.so` (Dart) or `libflutter.so` (the engine) the symbols are in the
release run's `.aab`, under `BUNDLE-METADATA/com.android.tools.build.debugsymbols`.
Android 11 keeps no stack for a native crash. The report then has `status`, the
signal's number (11 SIGSEGV, 6 SIGABRT, 5 SIGTRAP), and `importance`, how visible
the app was (100 is the foreground). A status of 0 means Android did not note it.
