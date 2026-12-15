//
//  FFmpegRuntime.h
//  SenkoApp
//
//  The C side of the `ffmpeg` native tool (FFmpegTool.swift): fftools keeps
//  its state in C globals and thread-locals that Swift cannot reach.
//

#ifndef FFmpegRuntime_h
#define FFmpegRuntime_h

#include <stdbool.h>

/// Runs `ffmpeg_main` once on the calling thread. Resets fftools' global state
/// first, routes stdio to the given descriptors and guest paths through
/// `resolve(context, path, writing)` (a malloc'd host path, or NULL), and
/// restores the SIGINT/SIGTERM/SIGPIPE handlers afterwards. `abort_requested` is
/// checked before starting and after the run; returns 130 when it was set.
/// Callers must serialize invocations: FFmpeg's state is process-global.
int senko_ffmpeg_run(int argc, char *_Nullable *_Nonnull argv,
                     void *_Nullable context,
                     char *_Nullable (*_Nullable resolve)(void *_Nullable context, const char *_Nullable path, int writing),
                     int input, int output, int error,
                     bool (*_Nonnull abort_requested)(void));

/// Asks a running `senko_ffmpeg_run` to stop. Safe from any thread.
void senko_ffmpeg_request_abort(void);

#endif /* FFmpegRuntime_h */
