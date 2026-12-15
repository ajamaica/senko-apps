// Reconstructed from exposed ABI and frozen native observations. See
// docs/cleanroom/ios/ffmpeg-runtime-independent.md.
#include "FFmpegRuntime.h"
#include <stdint.h>
#include <stddef.h>
#include <signal.h>

// The framework header owns the entry-point prototypes, so a signature change fails the build.
#include <FFmpeg/FFmpeg.h>

extern __thread int noff_stdout_fd;
extern __thread int noff_stderr_fd;
extern void noff_av_log_redirect_start(void);
extern void noff_av_log_redirect_stop(void);
extern int nb_input_files;
extern int nb_output_files;
extern void * input_files;
extern void * output_files;
extern void * filtergraphs;
extern int nb_filtergraphs;
extern int64_t stats_period;
extern int stdin_interaction;
extern float audio_drift_threshold;
extern float dts_delta_threshold;
extern float dts_error_threshold;
extern float frame_drop_threshold;
extern int do_benchmark;
extern int do_benchmark_all;
extern int do_hex_dump;
extern int do_pkt_dump;
extern int copy_ts;
extern int start_at_zero;
extern int copy_tb;
extern int debug_ts;
extern int exit_on_error;
extern int abort_on_flags;
extern int print_stats;
extern float max_error_rate;
extern int filter_complex_nbthreads;
extern int vstats_version;
extern int auto_conversion_filters;
extern int do_psnr;
extern int ignore_unknown_streams;
extern int copy_unknown_streams;
extern int recast_media;
extern int hide_banner;
extern void * vstats_file;
extern void * vstats_filename;
extern void * progress_avio;
extern void * filter_nbthreads;
extern void * filter_hw_device;
extern void * sdp_filename;
extern int nb_output_dumped;

static void initializeCommandState(void) {
    ffmpeg_reset_statics();
    abort_on_flags = 0;
    audio_drift_threshold = 0.1f;
    auto_conversion_filters = 1;
    copy_tb = -1;
    copy_ts = 0;
    copy_unknown_streams = 0;
    debug_ts = 0;
    do_benchmark = 0;
    do_benchmark_all = 0;
    do_hex_dump = 0;
    do_pkt_dump = 0;
    do_psnr = 0;
    dts_delta_threshold = 10.0f;
    dts_error_threshold = 108000.0f;
    exit_on_error = 0;
    filter_complex_nbthreads = 0;
    filter_hw_device = NULL;
    filter_nbthreads = NULL;
    filtergraphs = NULL;
    frame_drop_threshold = 0.0f;
    hide_banner = 0;
    ignore_unknown_streams = 0;
    input_files = NULL;
    max_error_rate = (2.0f / 3.0f);
    nb_filtergraphs = 0;
    nb_input_files = 0;
    nb_output_dumped = 0;
    nb_output_files = 0;
    output_files = NULL;
    print_stats = -1;
    progress_avio = NULL;
    recast_media = 0;
    sdp_filename = NULL;
    start_at_zero = 0;
    stats_period = 500000;
    stdin_interaction = 0;
    vstats_file = NULL;
    vstats_filename = NULL;
    vstats_version = 2;
}

void senko_ffmpeg_request_abort(void) {
    avpriv_senko_request_abort();
}

int senko_ffmpeg_run(int argc, char **argv, void *context,
                     char *(*resolve)(void *, const char *, int),
                     int input, int output, int error,
                     bool (*abort_requested)(void)) {
    const int watchedSignals[] = { SIGINT, SIGTERM, SIGPIPE };
    struct sigaction previous[3];
    for (size_t index = 0; index < 3; ++index) {
        sigaction(watchedSignals[index], NULL, &previous[index]);
    }

    initializeCommandState();
    noff_stdout_fd = output;
    noff_stderr_fd = error;
    avpriv_senko_set_runtime(context, resolve, input, output, error);
    noff_av_log_redirect_start();

    if (abort_requested()) {
        senko_ffmpeg_request_abort();
    }
    int result = 130;
    if (!avpriv_senko_interrupted()) {
        result = ffmpeg_main(argc, argv);
    }
    if (abort_requested()) {
        result = 130;
    }

    noff_av_log_redirect_stop();
    noff_stdout_fd = -1;
    noff_stderr_fd = -1;
    avpriv_senko_set_runtime(NULL, NULL, -1, -1, -1);
    for (size_t index = 0; index < 3; ++index) {
        sigaction(watchedSignals[index], &previous[index], NULL);
    }
    return result;
}
