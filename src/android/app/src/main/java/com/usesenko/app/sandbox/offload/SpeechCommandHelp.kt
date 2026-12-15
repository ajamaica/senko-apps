package com.usesenko.app.sandbox.offload

internal val speechCommandHelp: String = """
    android-speech - speech recognition with the system recognizer.

    Usage:
      android-speech <subcommand> [options]

    Subcommands:
      transcribe   Turn speech from the system microphone into text
      listen       Older alias of transcribe
      languages    List the locales recognition supports
      status       Report whether recognition is available

    Options:
      --source <mic|path>   Where the audio comes from: mic (default) or an audio file path
      --duration <seconds>  How long to record from the microphone (default 30)
      --language <locale>   Locale to recognize, such as en-US; for languages, keep only
                            the locales that start with this prefix
      --max <n>             Largest number of result candidates (default 3)
      --compact             Print the JSON on one line
      -q, --quiet           Print only the data: for an error, only its error code
      -h, --help            Show this help (after a subcommand)
      Options can also be written --name=value.

    Examples:
      android-speech transcribe --duration 10
      android-speech transcribe --language en-US
      android-speech transcribe --source /var/senko/attachments/memo.m4a
      android-speech languages
      android-speech languages --language en
      android-speech status

    Notes:
      Transcribing from the microphone needs the RECORD_AUDIO permission.
      Transcribing an audio file is not supported on Android yet: the command says
      whether the path was found and then fails with the error not_supported.
""".trimIndent() + "\n"
