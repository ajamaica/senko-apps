/*
 * Per-thread stdout/stderr redirection for fftools running inside the app.
 *
 * deps/build_ffmpeg.sh force-includes this header into every fftools source
 * file. The stdio calls fftools makes are then routed to descriptors the host
 * sets for the calling thread, so one in-process ffmpeg run can be captured
 * without touching the process-wide descriptors 1 and 2.
 *
 * This file is part of the Senko build of FFmpeg and, like FFmpeg, is free
 * software: you can redistribute it and/or modify it under the terms of the
 * GNU Lesser General Public License as published by the Free Software
 * Foundation; either version 2.1 of the License, or (at your option) any
 * later version. It is distributed WITHOUT ANY WARRANTY; see the GNU Lesser
 * General Public License for details.
 */
#ifndef FFTOOLS_STDIO_REDIRECT_H
#define FFTOOLS_STDIO_REDIRECT_H

#include <stdarg.h>
#include <stdio.h>

#include "libavutil/file_open.h"

/* Descriptors for the calling thread's stdout and stderr text; -1 passes the
 * text through to the real stream. The host sets them around ffmpeg_main(). */
extern _Thread_local int noff_stdout_fd;
extern _Thread_local int noff_stderr_fd;

/* Sends FFmpeg's log to the calling thread's current noff_stderr_fd, from every
 * thread (codec workers included), until noff_av_log_redirect_stop(). */
void noff_av_log_redirect_start(void);
void noff_av_log_redirect_stop(void);

int noff_redirect_fprintf(FILE *stream, const char *format, ...)
    __attribute__((__format__(__printf__, 2, 3)));
int noff_redirect_printf(const char *format, ...)
    __attribute__((__format__(__printf__, 1, 2)));
int noff_redirect_vfprintf(FILE *stream, const char *format, va_list args)
    __attribute__((__format__(__printf__, 2, 0)));
int noff_redirect_fputs(const char *text, FILE *stream);

/* fftools/ffmpeg.c defines these two without a prior prototype: the build
 * script renames its main(), and patch 0001 adds the reset function. FFmpeg
 * compiles with missing prototypes as an error, so declare them here. */
int ffmpeg_main(int argc, char **argv);
void ffmpeg_reset_statics(void);

/* Defined after the declarations above so they keep naming the real functions. */
#define fprintf  noff_redirect_fprintf
#define printf   noff_redirect_printf
#define vfprintf noff_redirect_vfprintf
#define fputs    noff_redirect_fputs

/* Files fftools opens by name go through FFmpeg's opener, which the runtime
 * file-access patch hooks for guest path resolution. */
#define fopen avpriv_fopen_utf8

#endif /* FFTOOLS_STDIO_REDIRECT_H */
