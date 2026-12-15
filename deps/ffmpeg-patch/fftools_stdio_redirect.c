/*
 * Per-thread stdout/stderr redirection for fftools running inside the app.
 * See fftools_stdio_redirect.h for the contract.
 *
 * This file is part of the Senko build of FFmpeg and, like FFmpeg, is free
 * software: you can redistribute it and/or modify it under the terms of the
 * GNU Lesser General Public License as published by the Free Software
 * Foundation; either version 2.1 of the License, or (at your option) any
 * later version. It is distributed WITHOUT ANY WARRANTY; see the GNU Lesser
 * General Public License for details.
 */
#include <errno.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "libavutil/log.h"

_Thread_local int noff_stdout_fd = -1;
_Thread_local int noff_stderr_fd = -1;

/* Log lines come from codec and filter worker threads too, which never see the
 * caller's thread-locals, so the log target is one process-wide value. */
static atomic_int log_fd = -1;
static pthread_mutex_t log_lock = PTHREAD_MUTEX_INITIALIZER;
static int log_line_start = 1; /* guarded by log_lock */

static int write_fully(int fd, const char *bytes, size_t length)
{
    while (length > 0) {
        ssize_t written = write(fd, bytes, length);
        if (written < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        bytes += written;
        length -= (size_t)written;
    }
    return 0;
}

static int descriptor_for(FILE *stream)
{
    if (stream == stdout)
        return noff_stdout_fd;
    if (stream == stderr)
        return noff_stderr_fd;
    return -1;
}

/* Formats into a stack buffer, or a heap one for long text, then writes it. */
static int write_formatted(int fd, const char *format, va_list args)
{
    char small[1024];
    va_list again;
    va_copy(again, args);
    int length = vsnprintf(small, sizeof small, format, args);
    if (length < 0) {
        va_end(again);
        return length;
    }
    char *text = small;
    if ((size_t)length >= sizeof small) {
        text = malloc((size_t)length + 1);
        if (!text) {
            va_end(again);
            errno = ENOMEM;
            return -1;
        }
        vsnprintf(text, (size_t)length + 1, format, again);
    }
    va_end(again);
    int result = write_fully(fd, text, (size_t)length) == 0 ? length : -1;
    if (text != small)
        free(text);
    return result;
}

int noff_redirect_vfprintf(FILE *stream, const char *format, va_list args)
{
    int fd = descriptor_for(stream);
    if (fd < 0)
        return vfprintf(stream, format, args);
    return write_formatted(fd, format, args);
}

int noff_redirect_fprintf(FILE *stream, const char *format, ...)
{
    va_list args;
    va_start(args, format);
    int result = noff_redirect_vfprintf(stream, format, args);
    va_end(args);
    return result;
}

int noff_redirect_printf(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    int result = noff_redirect_vfprintf(stdout, format, args);
    va_end(args);
    return result;
}

int noff_redirect_fputs(const char *text, FILE *stream)
{
    int fd = descriptor_for(stream);
    if (fd < 0)
        return fputs(text, stream);
    return write_fully(fd, text, strlen(text)) == 0 ? 1 : EOF;
}

static void log_to_descriptor(void *context, int level, const char *format, va_list args)
{
    int fd = atomic_load(&log_fd);
    if (fd < 0) {
        av_log_default_callback(context, level, format, args);
        return;
    }
    if ((level & 0xff) > av_log_get_level())
        return;

    char line[1024];
    va_list again;
    va_copy(again, args);
    pthread_mutex_lock(&log_lock);
    int line_start = log_line_start;
    int length = av_log_format_line2(context, level, format, args, line, sizeof line, &log_line_start);
    if (length >= (int)sizeof line) {
        char *longer = malloc((size_t)length + 1);
        if (longer) {
            log_line_start = line_start;
            av_log_format_line2(context, level, format, again, longer, length + 1, &log_line_start);
            write_fully(fd, longer, (size_t)length);
            free(longer);
        } else {
            write_fully(fd, line, sizeof line - 1);
        }
    } else if (length > 0) {
        write_fully(fd, line, (size_t)length);
    }
    pthread_mutex_unlock(&log_lock);
    va_end(again);
}

void noff_av_log_redirect_start(void)
{
    pthread_mutex_lock(&log_lock);
    log_line_start = 1;
    pthread_mutex_unlock(&log_lock);
    atomic_store(&log_fd, noff_stderr_fd);
    av_log_set_callback(log_to_descriptor);
}

void noff_av_log_redirect_stop(void)
{
    av_log_set_callback(av_log_default_callback);
    atomic_store(&log_fd, -1);
}
