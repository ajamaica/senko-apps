/// Expected accessibility transcripts for the chat screen and tool sheet
/// characterisation tests, recorded from the code before the chat-core PR 8
/// rewrite (see ChatScreenTestSupport for how to re-record).
// swiftlint:disable file_length
enum ChatScreenGoldens {
    static let toolFingerprint = "os=27.1 model=iPhone19,4 screen=466.00x678.00 scale=3.00 category=UICTContentSizeCategoryL mono=216.98x15.51 headline=132.99 lang=en"

    static let toolShell = #"""
    ## shell-live
    - "$ make build" traits=text frame=26,94,97x16
    - "green ok⏎see https://example.com/docs, and github.com/foo⏎tab	here �bell after o…"(len=2193,h=c553903617e57d71) traits=text frame=26,110,249x1330
    - "CPU #%" traits=text
    - "MEM #" traits=text
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Terminal" traits=text frame=40,704,60x21
    - "Build the project with make" traits=text frame=40,726,162x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## shell-done-1000-lines
    - "$ seq 1000" traits=text frame=26,94,81x16
    - "line 1⏎line 2⏎line 3⏎line 4⏎line 5⏎line 6⏎line 7⏎line 8⏎line 9⏎line 10⏎line 11⏎l…"(len=310,h=8bf4d9cd62ca63b3) traits=text frame=26,110,56x718
    - "line 41⏎line 42⏎line 43⏎line 44⏎line 45⏎line 46⏎line 47⏎line 48⏎line 49⏎line 50⏎…"(len=319,h=49153e62ecb3e989) traits=text frame=26,828,56x718
    - "line 81⏎line 82⏎line 83⏎line 84⏎line 85⏎line 86⏎line 87⏎line 88⏎line 89⏎line 90⏎…"(len=340,h=5d18fc7e930136b8) traits=text frame=26,1545,64x718
    - "line 121⏎line 122⏎line 123⏎line 124⏎line 125⏎line 126⏎line 127⏎line 128⏎line 129…"(len=359,h=ade44c01926d4f1d) traits=text frame=26,2263,64x718
    - "line 161⏎line 162⏎line 163⏎line 164⏎line 165⏎line 166⏎line 167⏎line 168⏎line 169…"(len=359,h=f44bc2319b7f6942) traits=text frame=26,2981,64x718
    - "line 201⏎line 202⏎line 203⏎line 204⏎line 205⏎line 206⏎line 207⏎line 208⏎line 209…"(len=359,h=d62d5463a442c61d) traits=text frame=26,3698,64x718
    - "line 241⏎line 242⏎line 243⏎line 244⏎line 245⏎line 246⏎line 247⏎line 248⏎line 249…"(len=359,h=e4ffc8e5f106296d) traits=text frame=26,4416,64x718
    - "line 281⏎line 282⏎line 283⏎line 284⏎line 285⏎line 286⏎line 287⏎line 288⏎line 289…"(len=359,h=be7cfd5ed0f31664) traits=text frame=26,5134,64x718
    - "line 321⏎line 322⏎line 323⏎line 324⏎line 325⏎line 326⏎line 327⏎line 328⏎line 329…"(len=359,h=1da1db666f4f9a1d) traits=text frame=26,5851,64x718
    - "line 361⏎line 362⏎line 363⏎line 364⏎line 365⏎line 366⏎line 367⏎line 368⏎line 369…"(len=359,h=e8a420a212204086) traits=text frame=26,6569,64x718
    - "Load more (200 lines)" traits=button frame=44,7299,155x18
    - "Load all" traits=button frame=216,7299,46x18
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Terminal" traits=text frame=45,760,60x21
    - "2s" traits=text frame=277,774,13x13
    - "seq 1000" traits=text frame=45,782,54x18
    ## shell-failed-empty
    - "$ " traits=text frame=26,94,16x16
    - " " traits=text frame=26,110,8x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "Close" id=xmark.circle.fill traits=image frame=18,771,18x18
    - "Terminal" traits=text frame=45,760,60x21
    - "1m 15s" traits=text frame=250,774,40x13
    - "Shell command" traits=text frame=45,782,92x18
    ## shell-snapshot
    - "$ ls -la" traits=text frame=26,94,64x16
    - "file 1⏎file 2⏎file 3⏎file 4⏎file 5⏎file 6⏎file 7⏎file 8⏎file 9⏎file 10⏎file 11⏎f…"(len=310,h=8395279d0cb157e3) traits=text frame=26,110,56x718
    - "file 41⏎file 42⏎file 43⏎file 44⏎file 45" traits=text frame=26,828,56x88
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Terminal" traits=text frame=45,760,60x21
    - "0.4s" traits=text frame=263,774,27x13
    - "ls -la" traits=text frame=45,782,28x18
    ## shell-docked-live
    - "$ make build" traits=text frame=26,90,97x16
    - "green ok⏎see https://example.com/docs, and github.com/foo⏎tab	here �bell after o…"(len=2193,h=c553903617e57d71) traits=text frame=26,106,378x916
    - "CPU #%" traits=text
    - "MEM #" traits=text
    - "Computer" id=desktopcomputer traits=image frame=18,24,19x16
    - "Computer" traits=text frame=49,20,81x23
    - "Open terminal" id=arrow.up.forward.square traits=button frame=322,10,44x44
    - "Close Senko Computer" id=xmark traits=button frame=376,10,44x44
    - "<progress>" value="1" traits=updates frame=16,572,16x16
    - "Terminal" traits=text frame=40,560,60x21
    - "Build the project with make" traits=text frame=40,582,162x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,614,48x48
    - "Live" traits=text frame=211,629,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=364,614,48x48
    """#

    static let toolLazy = #"""
    ## lazy-initial
    - "$ seq 1000" traits=text frame=26,94,81x16
    - "line 1⏎line 2⏎line 3⏎line 4⏎line 5⏎line 6⏎line 7⏎line 8⏎line 9⏎line 10⏎line 11⏎l…"(len=310,h=8bf4d9cd62ca63b3) traits=text frame=26,110,56x718
    - "line 41⏎line 42⏎line 43⏎line 44⏎line 45⏎line 46⏎line 47⏎line 48⏎line 49⏎line 50⏎…"(len=319,h=49153e62ecb3e989) traits=text frame=26,828,56x718
    - "line 81⏎line 82⏎line 83⏎line 84⏎line 85⏎line 86⏎line 87⏎line 88⏎line 89⏎line 90⏎…"(len=340,h=5d18fc7e930136b8) traits=text frame=26,1545,64x718
    - "line 121⏎line 122⏎line 123⏎line 124⏎line 125⏎line 126⏎line 127⏎line 128⏎line 129…"(len=359,h=ade44c01926d4f1d) traits=text frame=26,2263,64x718
    - "line 161⏎line 162⏎line 163⏎line 164⏎line 165⏎line 166⏎line 167⏎line 168⏎line 169…"(len=359,h=f44bc2319b7f6942) traits=text frame=26,2981,64x718
    - "line 201⏎line 202⏎line 203⏎line 204⏎line 205⏎line 206⏎line 207⏎line 208⏎line 209…"(len=359,h=d62d5463a442c61d) traits=text frame=26,3698,64x718
    - "line 241⏎line 242⏎line 243⏎line 244⏎line 245⏎line 246⏎line 247⏎line 248⏎line 249…"(len=359,h=e4ffc8e5f106296d) traits=text frame=26,4416,64x718
    - "line 281⏎line 282⏎line 283⏎line 284⏎line 285⏎line 286⏎line 287⏎line 288⏎line 289…"(len=359,h=be7cfd5ed0f31664) traits=text frame=26,5134,64x718
    - "line 321⏎line 322⏎line 323⏎line 324⏎line 325⏎line 326⏎line 327⏎line 328⏎line 329…"(len=359,h=1da1db666f4f9a1d) traits=text frame=26,5851,64x718
    - "line 361⏎line 362⏎line 363⏎line 364⏎line 365⏎line 366⏎line 367⏎line 368⏎line 369…"(len=359,h=e8a420a212204086) traits=text frame=26,6569,64x718
    - "Load more (200 lines)" traits=button frame=44,7299,155x18
    - "Load all" traits=button frame=216,7299,46x18
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Terminal" traits=text frame=45,760,60x21
    - "seq 1000" traits=text frame=45,782,54x18
    load-more-label: Load more (200 lines)
    ## lazy-after-more
    - "$ seq 1000" traits=text frame=26,94,81x16
    - "line 1⏎line 2⏎line 3⏎line 4⏎line 5⏎line 6⏎line 7⏎line 8⏎line 9⏎line 10⏎line 11⏎l…"(len=310,h=8bf4d9cd62ca63b3) traits=text frame=26,110,56x718
    - "line 41⏎line 42⏎line 43⏎line 44⏎line 45⏎line 46⏎line 47⏎line 48⏎line 49⏎line 50⏎…"(len=319,h=49153e62ecb3e989) traits=text frame=26,828,56x718
    - "line 81⏎line 82⏎line 83⏎line 84⏎line 85⏎line 86⏎line 87⏎line 88⏎line 89⏎line 90⏎…"(len=340,h=5d18fc7e930136b8) traits=text frame=26,1545,64x718
    - "line 121⏎line 122⏎line 123⏎line 124⏎line 125⏎line 126⏎line 127⏎line 128⏎line 129…"(len=359,h=ade44c01926d4f1d) traits=text frame=26,2263,64x718
    - "line 161⏎line 162⏎line 163⏎line 164⏎line 165⏎line 166⏎line 167⏎line 168⏎line 169…"(len=359,h=f44bc2319b7f6942) traits=text frame=26,2981,64x718
    - "line 201⏎line 202⏎line 203⏎line 204⏎line 205⏎line 206⏎line 207⏎line 208⏎line 209…"(len=359,h=d62d5463a442c61d) traits=text frame=26,3698,64x718
    - "line 241⏎line 242⏎line 243⏎line 244⏎line 245⏎line 246⏎line 247⏎line 248⏎line 249…"(len=359,h=e4ffc8e5f106296d) traits=text frame=26,4416,64x718
    - "line 281⏎line 282⏎line 283⏎line 284⏎line 285⏎line 286⏎line 287⏎line 288⏎line 289…"(len=359,h=be7cfd5ed0f31664) traits=text frame=26,5134,64x718
    - "line 321⏎line 322⏎line 323⏎line 324⏎line 325⏎line 326⏎line 327⏎line 328⏎line 329…"(len=359,h=1da1db666f4f9a1d) traits=text frame=26,5851,64x718
    - "line 361⏎line 362⏎line 363⏎line 364⏎line 365⏎line 366⏎line 367⏎line 368⏎line 369…"(len=359,h=e8a420a212204086) traits=text frame=26,6569,64x718
    - "line 401⏎line 402⏎line 403⏎line 404⏎line 405⏎line 406⏎line 407⏎line 408⏎line 409…"(len=359,h=d32c071502ae781d) traits=text frame=26,7287,64x718
    - "line 441⏎line 442⏎line 443⏎line 444⏎line 445⏎line 446⏎line 447⏎line 448⏎line 449…"(len=359,h=6fb395ebd013e88d) traits=text frame=26,8004,64x718
    - "line 481⏎line 482⏎line 483⏎line 484⏎line 485⏎line 486⏎line 487⏎line 488⏎line 489…"(len=359,h=323afed312588fa4) traits=text frame=26,8722,64x718
    - "line 521⏎line 522⏎line 523⏎line 524⏎line 525⏎line 526⏎line 527⏎line 528⏎line 529…"(len=359,h=a17285991dfae96d) traits=text frame=26,9440,64x718
    - "line 561⏎line 562⏎line 563⏎line 564⏎line 565⏎line 566⏎line 567⏎line 568⏎line 569…"(len=359,h=60cf9909529c46c2) traits=text frame=26,10157,64x718
    - "Load more (200 lines)" traits=button frame=44,10887,155x18
    - "Load all" traits=button frame=216,10887,46x18
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Terminal" traits=text frame=45,760,60x21
    - "seq 1000" traits=text frame=45,782,54x18
    ## lazy-after-all
    - "$ seq 1000" traits=text frame=26,94,81x16
    - "line 1⏎line 2⏎line 3⏎line 4⏎line 5⏎line 6⏎line 7⏎line 8⏎line 9⏎line 10⏎line 11⏎l…"(len=310,h=8bf4d9cd62ca63b3) traits=text frame=26,110,56x718
    - "line 41⏎line 42⏎line 43⏎line 44⏎line 45⏎line 46⏎line 47⏎line 48⏎line 49⏎line 50⏎…"(len=319,h=49153e62ecb3e989) traits=text frame=26,828,56x718
    - "line 81⏎line 82⏎line 83⏎line 84⏎line 85⏎line 86⏎line 87⏎line 88⏎line 89⏎line 90⏎…"(len=340,h=5d18fc7e930136b8) traits=text frame=26,1545,64x718
    - "line 121⏎line 122⏎line 123⏎line 124⏎line 125⏎line 126⏎line 127⏎line 128⏎line 129…"(len=359,h=ade44c01926d4f1d) traits=text frame=26,2263,64x718
    - "line 161⏎line 162⏎line 163⏎line 164⏎line 165⏎line 166⏎line 167⏎line 168⏎line 169…"(len=359,h=f44bc2319b7f6942) traits=text frame=26,2981,64x718
    - "line 201⏎line 202⏎line 203⏎line 204⏎line 205⏎line 206⏎line 207⏎line 208⏎line 209…"(len=359,h=d62d5463a442c61d) traits=text frame=26,3698,64x718
    - "line 241⏎line 242⏎line 243⏎line 244⏎line 245⏎line 246⏎line 247⏎line 248⏎line 249…"(len=359,h=e4ffc8e5f106296d) traits=text frame=26,4416,64x718
    - "line 281⏎line 282⏎line 283⏎line 284⏎line 285⏎line 286⏎line 287⏎line 288⏎line 289…"(len=359,h=be7cfd5ed0f31664) traits=text frame=26,5134,64x718
    - "line 321⏎line 322⏎line 323⏎line 324⏎line 325⏎line 326⏎line 327⏎line 328⏎line 329…"(len=359,h=1da1db666f4f9a1d) traits=text frame=26,5851,64x718
    - "line 361⏎line 362⏎line 363⏎line 364⏎line 365⏎line 366⏎line 367⏎line 368⏎line 369…"(len=359,h=e8a420a212204086) traits=text frame=26,6569,64x718
    - "line 401⏎line 402⏎line 403⏎line 404⏎line 405⏎line 406⏎line 407⏎line 408⏎line 409…"(len=359,h=d32c071502ae781d) traits=text frame=26,7287,64x718
    - "line 441⏎line 442⏎line 443⏎line 444⏎line 445⏎line 446⏎line 447⏎line 448⏎line 449…"(len=359,h=6fb395ebd013e88d) traits=text frame=26,8004,64x718
    - "line 481⏎line 482⏎line 483⏎line 484⏎line 485⏎line 486⏎line 487⏎line 488⏎line 489…"(len=359,h=323afed312588fa4) traits=text frame=26,8722,64x718
    - "line 521⏎line 522⏎line 523⏎line 524⏎line 525⏎line 526⏎line 527⏎line 528⏎line 529…"(len=359,h=a17285991dfae96d) traits=text frame=26,9440,64x718
    - "line 561⏎line 562⏎line 563⏎line 564⏎line 565⏎line 566⏎line 567⏎line 568⏎line 569…"(len=359,h=60cf9909529c46c2) traits=text frame=26,10157,64x718
    - "line 601⏎line 602⏎line 603⏎line 604⏎line 605⏎line 606⏎line 607⏎line 608⏎line 609…"(len=359,h=8c1efe2ef8287c0d) traits=text frame=26,10875,64x718
    - "line 641⏎line 642⏎line 643⏎line 644⏎line 645⏎line 646⏎line 647⏎line 648⏎line 649…"(len=359,h=490f3f4b458e059d) traits=text frame=26,11593,64x718
    - "line 681⏎line 682⏎line 683⏎line 684⏎line 685⏎line 686⏎line 687⏎line 688⏎line 689…"(len=359,h=248239d3c5b8dc1c) traits=text frame=26,12310,64x718
    - "line 721⏎line 722⏎line 723⏎line 724⏎line 725⏎line 726⏎line 727⏎line 728⏎line 729…"(len=359,h=a3ec133b9b3cdb8d) traits=text frame=26,13028,64x718
    - "line 761⏎line 762⏎line 763⏎line 764⏎line 765⏎line 766⏎line 767⏎line 768⏎line 769…"(len=359,h=f2ade3c9ded61b1e) traits=text frame=26,13746,64x718
    - "line 801⏎line 802⏎line 803⏎line 804⏎line 805⏎line 806⏎line 807⏎line 808⏎line 809…"(len=359,h=8b716dfd9b0d8c8d) traits=text frame=26,14463,64x718
    - "line 841⏎line 842⏎line 843⏎line 844⏎line 845⏎line 846⏎line 847⏎line 848⏎line 849…"(len=359,h=9d323c68c9d4185d) traits=text frame=26,15181,64x718
    - "line 881⏎line 882⏎line 883⏎line 884⏎line 885⏎line 886⏎line 887⏎line 888⏎line 889…"(len=359,h=41c820d8b038a30c) traits=text frame=26,15899,64x718
    - "line 921⏎line 922⏎line 923⏎line 924⏎line 925⏎line 926⏎line 927⏎line 928⏎line 929…"(len=359,h=b1a21a28bc3c7eed) traits=text frame=26,16616,64x718
    - "line 961⏎line 962⏎line 963⏎line 964⏎line 965⏎line 966⏎line 967⏎line 968⏎line 969…"(len=360,h=2691bbd021e1317d) traits=text frame=26,17334,72x718
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=terminal traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Terminal" traits=text frame=45,760,60x21
    - "seq 1000" traits=text frame=45,782,54x18
    """#

    static let toolFiles = #"""
    ## read-done
    - "Plain Text Document" id=doc.text traits=image frame=98,93,10x13
    - "notes.txt" traits=text frame=115,90,57x18
    - "(86 B)" traits=text frame=178,92,32x15
    - "note 1⏎note 2⏎note 3⏎note 4⏎note 5⏎note 6⏎note 7⏎note 8⏎note 9⏎note 10⏎note 11⏎n…"(len=86,h=68a4502e192fe64) traits=text frame=26,133,56x214
    - "Info" id=info.circle traits=image frame=25,379,12x12
    - "/nonexistent/chat8/notes.txt" traits=text frame=44,378,188x14
    - "86 B" traits=text frame=253,378,29x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is reading File" traits=text frame=45,760,142x21
    - "notes.txt" traits=text frame=45,782,55x18
    ## read-live
    - "Plain Text Document" id=doc.text traits=image frame=113,93,10x13
    - "a.txt" traits=text frame=130,90,29x18
    - "(15 B)" traits=text frame=165,92,30x15
    - "partial⏎content" traits=text frame=26,133,56x34
    - "Info" id=info.circle traits=image frame=25,199,12x12
    - "/root/a.txt" traits=text frame=44,198,80x14
    - "15 B" traits=text frame=253,198,29x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Senko is reading File" traits=text frame=40,704,142x21
    - "a.txt" traits=text frame=40,726,28x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## write-streaming
    - "Plain Text Document" id=doc.text.fill traits=image frame=71,93,10x13
    - "main.swift" traits=text frame=89,90,63x18
    - "(30 B received)" traits=text frame=158,92,78x15
    - "import Foundation⏎print("hi")⏎" traits=text frame=26,133,137x52
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Senko is using Editor" traits=text frame=40,704,145x21
    - "main.swift" traits=text frame=40,726,62x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## write-streaming-empty
    - "Plain Text Document" id=doc.text.fill traits=image frame=68,93,10x13
    - "empty.swift" traits=text frame=85,90,71x18
    - "(16 B received)" traits=text frame=163,92,77x15
    - "fallback content" traits=text frame=26,133,129x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Senko is using Editor" traits=text frame=40,704,145x21
    - "empty.swift" traits=text frame=40,726,70x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## write-done
    - "Plain Text Document" id=doc.text.fill traits=image frame=104,93,10x13
    - "out.md" traits=text frame=122,90,44x18
    - "(44 B)" traits=text frame=171,92,32x15
    - "Wrote 120 bytes to /nonexistent/chat8/out.md" traits=text frame=26,133,193x34
    - "Info" id=info.circle traits=image frame=25,199,12x12
    - "/nonexistent/chat8/out.md" traits=text frame=44,198,181x14
    - "44 B" traits=text frame=253,198,29x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is using Editor" traits=text frame=45,760,145x21
    - "out.md" traits=text frame=45,782,43x18
    ## write-snapshot
    - "Plain Text Document" id=doc.text.fill traits=image frame=101,93,10x13
    - "snap.txt" traits=text frame=118,90,51x18
    - "(24 B)" traits=text frame=175,92,31x15
    - "# From snapshot⏎line two" traits=text frame=26,133,121x34
    - "Info" id=info.circle traits=image frame=25,199,12x12
    - "/x/y/snap.txt" traits=text frame=44,198,94x14
    - "24 B" traits=text frame=253,198,29x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is using Editor" traits=text frame=45,760,145x21
    - "snap.txt" traits=text frame=45,782,50x18
    """#

    static let toolEdits = #"""
    ## edit-done
    - "Compose" id=square.and.pencil traits=image frame=105,93,13x13
    - "app.py" traits=text frame=124,90,41x18
    - "(49 B)" traits=text frame=171,92,32x15
    - "- def a():⏎-     return 1" traits=text frame=26,121,113x34
    - "+ def a():⏎+     return 2⏎+ # done" traits=text frame=26,158,113x52
    - "Edited" traits=text frame=26,243,39x18
    - "/root/src/app.py" traits=text frame=69,245,116x14
    - "(1 replacement, 234 bytes)" traits=text frame=26,265,147x17
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is editing File" traits=text frame=45,760,138x21
    - "0.3s" traits=text frame=263,774,27x13
    - "app.py" traits=text frame=45,782,40x18
    ## edit-failed
    - "Compose" id=square.and.pencil traits=image frame=109,93,13x13
    - "app.py" traits=text frame=127,90,41x18
    - "(8 B)" traits=text frame=174,92,25x15
    - "- missing" traits=text frame=26,121,72x16
    - "+ x" traits=text frame=26,140,24x16
    - "Failed to edit" traits=text frame=26,176,78x18
    - "/root/src/app.py" traits=text frame=108,178,116x14
    - "old_string not found in /root/src/app.py.⏎First 20 lines:⏎src 1⏎src 2⏎src 3⏎src …"(len=188,h=445efc0a134fc92) traits=text frame=26,198,217x84
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Close" id=xmark.circle.fill traits=image frame=18,771,18x18
    - "Senko is editing File" traits=text frame=45,760,138x21
    - "app.py" traits=text frame=45,782,40x18
    ## edit-cancelled
    - "Compose" id=square.and.pencil traits=image frame=116,93,13x13
    - "c.txt" traits=text frame=135,90,28x18
    - "(1 B)" traits=text frame=169,92,23x15
    - "- a" traits=text frame=26,121,24x16
    - "Cancelled" traits=text frame=26,264,61x18
    - "/root/c.txt" traits=text frame=91,266,80x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Stop Button In A Filled Circle" id=stop.circle.fill traits=image frame=18,771,18x18
    - "Senko is editing File" traits=text frame=45,760,138x21
    - "c.txt" traits=text frame=45,782,28x18
    ## edit-streaming
    - "Compose" id=square.and.pencil traits=image frame=93,93,13x13
    - "s.txt" traits=text frame=112,90,28x18
    - "(streaming…)" traits=text frame=146,92,69x15
    - "- partial⏎- old" traits=text frame=26,121,72x34
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Senko is editing File" traits=text frame=40,704,138x21
    - "s.txt" traits=text frame=40,726,28x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## edit-no-args
    - "Plain Text Document" id=doc.text.fill traits=image frame=127,92,10x13
    - "(16 B)" traits=text frame=150,90,30x15
    - "Edited something" traits=text frame=26,130,129x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is editing File" traits=text frame=45,760,138x21
    - "Edit file" traits=text frame=45,782,45x18
    """#

    static let toolBrowser = #"""
    ## browser-live-loading
    - "Senko Computer" traits=text frame=86,22,134x23
    - "navigate" traits=text frame=22,85,49x17
    - "https://example.com/start" traits=text frame=99,85,144x17
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "Globe" id=globe traits=image frame=137,372,32x32
    - "Loading..." traits=text frame=124,414,58x18
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Browser" traits=text frame=40,704,57x21
    - "navigate" traits=text frame=40,726,52x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## browser-live-image
    - "click" traits=text frame=22,85,26x17
    - "https://example.com/page" traits=text frame=76,85,145x17
    - "" traits=image frame=12,119,282x176
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Browser" traits=text frame=40,704,57x21
    - "click" traits=text frame=40,726,27x18
    - "Previous step" id=chevron.backward traits=button frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## browser-js-text-inherits-url
    - "execute_js" traits=text frame=22,85,63x17
    - "https://example.com/page" traits=text frame=113,85,145x17
    - "Embed Code" id=chevron.left.forwardslash.chevron.right traits=image frame=25,132,17x11
    - "JavaScript" traits=text frame=49,129,64x18
    - "21 B" traits=text frame=262,130,20x15
    - "return document.title" traits=text frame=24,169,156x14
    - "Globe" id=globe traits=image frame=124,221,12x12
    - "Result" traits=text frame=143,218,40x18
    - "{"title": "Example"}" traits=text frame=26,260,161x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,715,18x18
    - "Browser" traits=text frame=45,704,57x21
    - "execute_js" traits=text frame=45,726,68x18
    - "Previous step" id=chevron.backward traits=button frame=24,758,48x48
    - "Step 3 of 3" traits=text frame=110,774,86x15
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## browser-done-image
    - "screenshot" traits=text frame=22,85,65x17
    - "" traits=image frame=12,119,282x176
    - "Globe" id=globe traits=image frame=124,320,12x12
    - "Result" traits=text frame=143,317,40x18
    - "Captured the page" traits=text frame=26,360,137x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Browser" traits=text frame=45,760,57x21
    - "screenshot" traits=text frame=45,782,69x18
    ## browser-done-empty
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Browser" traits=text frame=45,760,57x21
    - "Browser action" traits=text frame=45,782,90x18
    ## browser-snapshot-image
    - "navigate" traits=text frame=22,85,49x17
    - "https://snap.example" traits=text frame=99,85,116x17
    - "" traits=image frame=12,119,282x176
    - "Globe" id=globe traits=image frame=124,320,12x12
    - "Result" traits=text frame=143,317,40x18
    - "Loaded" traits=text frame=26,360,48x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Browser" traits=text frame=45,760,57x21
    - "2s" traits=text frame=277,774,13x13
    - "navigate" traits=text frame=45,782,52x18
    ## browser-snapshot-text
    - "get_text" traits=text frame=22,85,50x17
    - "Globe" id=globe traits=image frame=124,132,12x12
    - "Result" traits=text frame=143,129,40x18
    - "Page text from snapshot" traits=text frame=26,171,185x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=globe traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Browser" traits=text frame=45,760,57x21
    - "get_text" traits=text frame=45,782,54x18
    """#

    static let toolOther = #"""
    ## read-image
    - "" traits=image frame=12,80,282x176
    - "Globe" id=globe traits=image frame=124,282,12x12
    - "Result" traits=text frame=143,279,40x18
    - "Image 64x40" traits=text frame=26,321,89x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is reading Image" traits=text frame=45,760,161x21
    - "pic.png" traits=text frame=45,782,44x18
    ## read-image-missing
    - "missing.png" traits=text frame=119,84,69x17
    - "no file" traits=text frame=26,123,56x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Close" id=xmark.circle.fill traits=image frame=18,771,18x18
    - "Senko is reading Image" traits=text frame=45,760,161x21
    - "missing.png" traits=text frame=45,782,73x18
    ## memory-live
    - "Head Profile Showing The Brain" id=brain.head.profile traits=image frame=57,92,12x14
    - "memory_write" traits=text frame=77,90,89x18
    - "(25 B received)" traits=text frame=172,92,78x15
    - "Remember: tea, not coffee" traits=text frame=26,133,201x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "<progress>" value="1" traits=updates frame=16,716,16x16
    - "Senko is using Memory" traits=text frame=40,704,160x21
    - "memory_write" traits=text frame=40,726,88x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Live" traits=text frame=146,773,24x18
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    ## memory-done
    - "Head Profile Showing The Brain" id=brain.head.profile traits=image frame=82,92,12x14
    - "memory_get" traits=text frame=102,90,79x18
    - "(230 B)" traits=text frame=187,92,38x15
    - "fact 1⏎fact 2⏎fact 3⏎fact 4⏎fact 5⏎fact 6⏎fact 7⏎fact 8⏎fact 9⏎fact 10⏎fact 11⏎f…"(len=230,h=7d8a6c7046040cab) traits=text frame=26,133,56x538
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is using Memory" traits=text frame=45,760,160x21
    - "memory_get" traits=text frame=45,782,78x18
    ## memory-snapshot
    - "Head Profile Showing The Brain" id=brain.head.profile traits=image frame=75,92,12x14
    - "memory_search" traits=text frame=95,90,100x18
    - "(20 B)" traits=text frame=200,92,32x15
    - "snapshot memory text" traits=text frame=26,133,161x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,771,18x18
    - "Senko is using Memory" traits=text frame=45,760,160x21
    - "3s" traits=text frame=277,774,13x13
    - "memory_search" traits=text frame=45,782,98x18
    ## info
    - "Information block⏎second line" traits=text frame=26,82,137x34
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=arrow.triangle.2.circlepath traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,773,18x18
    - "Senko" traits=text frame=45,764,44x21
    ## no-status
    - "Head Profile Showing The Brain" id=brain.head.profile traits=image frame=129,91,12x14
    - "(1 B)" traits=text frame=155,91,23x15
    - "c" traits=text frame=26,131,8x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Senko is using Memory" traits=text frame=16,760,160x21
    - "Memory" traits=text frame=16,782,49x18
    ## empty-list
    - " " traits=text frame=26,82,8x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Open terminal" id=text.alignleft traits=button frame=318,234,48x48
    - "Senko" traits=text frame=16,764,44x21
    """#

    static let toolNavigation = #"""
    ## nav-middle
    - "Plain Text Document" id=doc.text.fill traits=image frame=115,93,10x13
    - "b.txt" traits=text frame=133,90,29x18
    - "(7 B)" traits=text frame=168,92,25x15
    - "Wrote b" traits=text frame=26,133,56x16
    - "Info" id=info.circle traits=image frame=25,181,12x12
    - "/root/b.txt" traits=text frame=44,180,80x14
    - "7 B" traits=text frame=260,180,22x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,715,18x18
    - "Senko is using Editor" traits=text frame=45,704,145x21
    - "##:##:##" traits=text
    - "b.txt" traits=text frame=45,726,28x18
    - "Previous step" id=chevron.backward traits=button frame=24,758,48x48
    - "Step 2 of 3" traits=text frame=110,774,86x15
    - "Next step" id=chevron.forward traits=button frame=234,758,48x48
    pasteboard after copy: "B body"
    ## nav-copied
    - "Plain Text Document" id=doc.text.fill traits=image frame=115,93,10x13
    - "b.txt" traits=text frame=133,90,29x18
    - "(7 B)" traits=text frame=168,92,25x15
    - "Wrote b" traits=text frame=26,133,56x16
    - "Info" id=info.circle traits=image frame=25,181,12x12
    - "/root/b.txt" traits=text frame=44,180,80x14
    - "7 B" traits=text frame=260,180,22x14
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,715,18x18
    - "Senko is using Editor" traits=text frame=45,704,145x21
    - "##:##:##" traits=text
    - "b.txt" traits=text frame=45,726,28x18
    - "Previous step" id=chevron.backward traits=button frame=24,758,48x48
    - "Step 2 of 3" traits=text frame=110,774,86x15
    - "Next step" id=chevron.forward traits=button frame=234,758,48x48
    ## nav-next
    - "Compose" id=square.and.pencil traits=image frame=115,93,13x13
    - "c.txt" traits=text frame=134,90,28x18
    - "(2 B)" traits=text frame=168,92,25x15
    - "- x" traits=text frame=26,121,24x16
    - "+ y" traits=text frame=26,140,24x16
    - "Edited" traits=text frame=26,243,39x18
    - "/root/c.txt" traits=text frame=69,245,80x14
    - "(1 replacement)" traits=text frame=26,265,87x17
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,715,18x18
    - "Senko is editing File" traits=text frame=45,704,138x21
    - "c.txt" traits=text frame=45,726,28x18
    - "Previous step" id=chevron.backward traits=button frame=24,758,48x48
    - "Step 3 of 3" traits=text frame=110,774,86x15
    - "Next step" id=chevron.forward traits=button,disabled frame=234,758,48x48
    copy button on next step: Copy
    pasteboard after edit copy: "OLD:⏎x⏎⏎NEW:⏎y"
    ## nav-first
    - "$ echo a" traits=text frame=26,94,64x16
    - "a" traits=text frame=26,110,8x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,715,18x18
    - "Terminal" traits=text frame=45,704,60x21
    - "echo a" traits=text frame=45,726,40x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Step 1 of 3" traits=text frame=110,774,86x15
    - "Next step" id=chevron.forward traits=button frame=234,758,48x48
    ## nav-first-after-copy-reset
    - "$ echo a" traits=text frame=26,94,64x16
    - "a" traits=text frame=26,110,8x16
    - "Senko Computer" traits=text frame=86,22,134x23
    - "Close Senko Computer" id=xmark traits=button frame=318,174,48x48
    - "Copy" id=doc.on.doc traits=button frame=318,234,48x48
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=18,715,18x18
    - "Terminal" traits=text frame=45,704,60x21
    - "echo a" traits=text frame=45,726,40x18
    - "Previous step" id=chevron.backward traits=button,disabled frame=24,758,48x48
    - "Step 1 of 3" traits=text frame=110,774,86x15
    - "Next step" id=chevron.forward traits=button frame=234,758,48x48
    """#

    static let toolFloating = #"""
    ## floating-running-middle
    - "x.swift" traits=text frame=26,749,22x7
    - "- let a = 1" traits=text frame=26,757,27x5
    - "+ let a = 2" traits=text frame=26,762,27x5
    - "<progress>" value="1" traits=updates frame=130,783,16x16
    - "Edit x.swift" traits=text frame=148,782,62x18
    - "Back" id=chevron.backward traits=button frame=218,781,20x20
    - "2/3" traits=text frame=240,785,20x13
    - "Forward" id=chevron.forward traits=button frame=262,781,20x20
    ## floating-after-Forward
    - "Globe" id=globe traits=image frame=22,745,100x65
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=131,783,16x16
    - "navigate" traits=text frame=151,782,53x18
    - "Back" id=chevron.backward traits=button frame=225,781,20x20
    - "3/3" traits=text frame=247,778,13x26
    - "Forward" id=chevron.forward traits=button,disabled frame=262,781,20x20
    ## floating-after-Back
    - "x.swift" traits=text frame=26,749,22x7
    - "- let a = 1" traits=text frame=26,757,27x5
    - "+ let a = 2" traits=text frame=26,762,27x5
    - "<progress>" value="1" traits=updates frame=130,783,16x16
    - "Edit x.swift" traits=text frame=148,782,62x18
    - "Back" id=chevron.backward traits=button frame=218,781,20x20
    - "2/3" traits=text frame=240,785,20x13
    - "Forward" id=chevron.forward traits=button frame=262,781,20x20
    ## floating-single-no-preview
    - "Selected" id=checkmark.circle.fill traits=image,selected frame=25,783,16x16
    - "npm test" traits=text frame=45,782,55x18
    """#

    static let toolFloatingOpen = #"""
    ## floating-computer
    - "$ ls" traits=text frame=14,749,15x7
    - "x" traits=text frame=14,757,3x5
    - "<progress>" value="1" traits=updates frame=118,783,16x16
    - "ls" traits=text frame=136,782,10x18
    - "CPU #%  MEM #" traits=text
    opened computer: []
    ## floating-computer-after-tap
    - "$ ls" traits=text frame=14,749,15x7
    - "x" traits=text frame=14,757,3x5
    - "<progress>" value="1" traits=updates frame=118,783,16x16
    - "ls" traits=text frame=136,782,10x18
    - "CPU #%  MEM #" traits=text
    ## floating-local-after-tap
    - "$ ls" traits=text frame=14,749,15x7
    - "x" traits=text frame=14,757,3x5
    - "<progress>" value="1" traits=updates frame=118,783,16x16
    - "ls" traits=text frame=136,782,10x18
    - "CPU #%  MEM #" traits=text
    """#

    static let chatFingerprint = "os=27.0 model=iPhone19,2 screen=402.00x874.00 scale=3.00 category=UICTContentSizeCategoryL mono=216.98x15.51 headline=132.99 lang=en voiceOut=false providers=true"

    static let chatBasics = #"""
    ## empty
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## history
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,265,390x68
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,269,298x60
    - "" id=messageCell.assistantHeader(uuid4) frame=0,341,390x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=16,345,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,374,390x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,376,358x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=16,380,299x20
    - "" id=messageCell.wholeMessage(uuid6) frame=0,415,390x68
    - "Question 2: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,419,298x60
    - "" id=messageCell.assistantHeader(uuid7) frame=0,491,390x24
    - "Open Soul settings" id=assistantHeader.uuid7 traits=button,text frame=16,495,71x20
    - "" id=messageCell.assistantBlock(uuid7, uuid8) frame=0,523,390x33
    - "" value="Answer 2. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,525,358x29
    - "" value="Answer 2. Bring water, layers and a map." traits=text frame=16,529,302x20
    - "" id=messageCell.assistantFooter(uuid7) frame=0,556,390x0
    - "" id=assistantFooter frame=0,556,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    processing=false input="" attachments=0 error=false slash=false mention=false

    """#

    static let chatStreaming = #"""
    ## streaming
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,265,390x68
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,269,298x60
    - "" id=messageCell.assistantHeader(uuid4) frame=0,341,390x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=16,345,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,374,390x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,376,358x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=16,380,299x20
    - "" id=messageCell.wholeMessage(uuid6) frame=0,415,390x48
    - "Now build it" id=userMessage traits=text frame=258,419,116x40
    - "" id=messageCell.assistantHeader(uuid7) frame=0,471,390x24
    - "Open Soul settings" id=assistantHeader.uuid7 traits=button,text frame=16,475,71x20
    - "" id=messageCell.assistantBlock(uuid7, uuid8) frame=0,503,390x33
    - "" value="Working on it" id=assistantTextBlock traits=text frame=16,505,358x29
    - "" value="Working on it" traits=text frame=16,509,99x20
    - "" id=messageCell.assistantFooter(uuid7) frame=0,544,390x0
    - "" id=assistantFooter frame=0,544,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Stop generating" id=chat.composer.stop traits=button frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## tool-running
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,265,390x68
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,269,298x60
    - "" id=messageCell.assistantHeader(uuid4) frame=0,341,390x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=16,345,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,374,390x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,376,358x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=16,380,299x20
    - "" id=messageCell.wholeMessage(uuid6) frame=0,415,390x48
    - "Now build it" id=userMessage traits=text frame=258,419,116x40
    - "" id=messageCell.assistantHeader(uuid7) frame=0,471,390x24
    - "Open Soul settings" id=assistantHeader.uuid7 traits=button,text frame=16,475,71x20
    - "" id=messageCell.assistantBlock(uuid7, uuid8) frame=0,503,390x33
    - "" value="Working on it" id=assistantTextBlock traits=text frame=16,505,358x29
    - "" value="Working on it" traits=text frame=16,509,99x20
    - "" id=messageCell.assistantBlock(uuid7, uuid9) frame=0,544,390x36
    - "make" value="Running" id=assistantShellBlock traits=button,text frame=54,554,33x16
    - "Stop" id=assistantShellBlock traits=button frame=93,550,24x24
    - "" id=messageCell.assistantFooter(uuid7) frame=0,588,390x0
    - "" id=assistantFooter frame=0,588,390x0
    - "" frame=28,739,334x20
    - "$ make" traits=text frame=26,654,22x7
    - "building…" traits=text frame=26,662,22x5
    - "<progress>" value="1" traits=updates frame=132,690,12x12
    - "make" traits=text frame=148,688,33x16
    - "CPU #%  MEM #" traits=text
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Stop generating" id=chat.composer.stop traits=button frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    after stop: userDidCancel=true processing=false input="" attachments=0 error=false slash=false mention=false
    ## after-stop
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,265,390x68
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,269,298x60
    - "" id=messageCell.assistantHeader(uuid4) frame=0,341,390x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=16,345,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,374,390x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,376,358x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=16,380,299x20
    - "" id=messageCell.wholeMessage(uuid6) frame=0,415,390x48
    - "Now build it" id=userMessage traits=text frame=258,419,116x40
    - "" id=messageCell.assistantHeader(uuid7) frame=0,471,390x24
    - "Open Soul settings" id=assistantHeader.uuid7 traits=button,text frame=16,475,71x20
    - "" id=messageCell.assistantBlock(uuid7, uuid8) frame=0,503,390x33
    - "" value="Working on it" id=assistantTextBlock traits=text frame=16,505,358x29
    - "" value="Working on it" traits=text frame=16,509,99x20
    - "" id=messageCell.assistantBlock(uuid7, uuid9) frame=0,544,390x36
    - "make" value="Running" id=assistantShellBlock traits=button,text frame=54,554,33x16
    - "" id=messageCell.assistantFooter(uuid7) frame=0,588,390x0
    - "" id=assistantFooter frame=0,588,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844

    """#

    static let chatBanners = #"""
    ## error-banner
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Warning" id=exclamationmark.triangle.fill traits=image frame=17,10,12x11
    - "The provider returned an error (429)." traits=text frame=37,8,210x14
    - "Dismiss error" id=xmark traits=button frame=362,9,12x12
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    after dismiss: processing=false input="" attachments=0 error=false slash=false mention=false
    ## transient-notice
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Older images were left out of this request." traits=text frame=12,8,238x14
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## suspended
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "<progress>" value="1" traits=updates frame=69,687,20x20
    - "Waiting for other tasks to complete..." traits=text frame=97,689,224x16
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## kernel-booting
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Booting Kernel" traits=text frame=145,429,101x18
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## kernel-failed
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Exclamation Mark In A Filled Circle" id=exclamationmark.circle.fill traits=image frame=184,394,22x22
    - "Kernel boot failed: no space left" traits=text frame=87,430,217x18
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844

    """#

    static let chatComposer = #"""
    ## typed
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" value="Hello there" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## attachments-pending
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" value="1" frame=125,684,14x14
    - "" traits=image frame=28,659,64x64
    - "Remove photo.png" id=xmark.circle.fill traits=button frame=75,655,21x21
    - "<progress>" value="1" traits=updates frame=100,659,65x65
    - "" value="Hello there" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## editing
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Exit Edit Mode" traits=button frame=84,784,109x28
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## slash-menu
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" value="/" frame=28,739,334x20
    - "/clear, Clear all messages in this session" traits=button frame=12,467,366x56
    - "/compact, Compress conversation history into summary" traits=button frame=12,523,366x56
    - "/memory, Writes on — tap to toggle, Memory on" traits=button,selected frame=12,579,366x56
    - "<model>Mark" traits=image
    - "/thinking" traits=text frame=52,646,63x18
    - "Not supported by current model" traits=text frame=52,665,195x16
    - "/skill-creator, Write or improve a <model> skill. Use when the user wants to cap…"(len=203,h=d1786a2d05d6c88f) traits=button
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    processing=false input="/" attachments=0 error=false slash=true mention=false
    ## composer-cleared
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844

    """#

    static let chatSheets = #"""
    ## options-sheet
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI29PresentationHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "New chat" traits=button frame=23,411,343x75
    - "" value="0" traits=button frame=293,509,60x27
    - "Spoken replies" value="0" traits=button frame=23,485,343x75
    - "On this phone" traits=header,text frame=23,577,343x39
    - "Terminal" traits=button frame=39,634,99x77
    - "Browser" traits=button frame=145,634,99x77
    - "Files" traits=button frame=252,634,99x77
    - "Chat details" traits=button frame=23,762,343x75
    - "" id=Chat options frame=8,325,374x52
    - "Chat options" traits=header frame=146,336,97x20
    - "Done" id=xmark traits=button frame=321,323,46x46
    - "Toolbar" id=Toolbar frame=8,310,374x526
    - "Sheet Grabber" value="Half screen" traits=button frame=147,306,96x23
    ## attachment-sheet
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI29PresentationHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "Add attachment" traits=text frame=31,560,123x19
    - "Take photo" traits=button frame=31,595,328x50
    - "Photos & videos" traits=button frame=31,656,328x50
    - "Choose file" traits=button frame=31,717,328x50
    - "Sheet Grabber" value="Half screen" traits=button frame=147,521,96x23
    clear request consumed: true
    ## clear-alert
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=SwiftUI.PlatformAlert frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "Clear Chat" traits=text frame=65,387,260x20
    - "All messages in this session will be permanently deleted." traits=text frame=65,415,260x38
    - "Clear" traits=button frame=199,473,140x48
    - "Clear" traits=button frame=199,473,140x48
    - "Clear" traits=text frame=248,487,41x20
    - "Cancel" traits=button frame=51,473,140x48
    - "Cancel" traits=button frame=51,473,140x48
    - "Cancel" traits=text frame=94,487,54x20
    ## compact-alert
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=SwiftUI.PlatformAlert frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "Context Near Capacity" traits=text frame=65,301,260x20
    - "Conversation context is nearly full. Compact the history to free up space before…"(len=151,h=13af1c8d83506f58) traits=text frame=65,329,260x98
    - "Compact & Send" traits=button frame=51,447,288x48
    - "Compact & Send" traits=button frame=51,447,288x48
    - "Compact & Send" traits=text frame=129,461,132x20
    - "Compact & Enable Auto-Compact" traits=button frame=51,503,288x48
    - "Compact & Enable Auto-Compact" traits=button frame=51,503,288x48
    - "Compact & Enable Auto-Compact" traits=text frame=63,517,264x20
    - "Cancel" traits=button frame=51,559,288x48
    - "Cancel" traits=button frame=51,559,288x48
    - "Cancel" traits=text frame=168,573,54x20
    """#

    static let chatWide = #"""
    ## wide-history
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,1180x48
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=613,120,411x40
    - "" id=messageCell.assistantHeader(uuid1) frame=0,172,1180x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=140,176,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,204,1180x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=140,206,900x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=140,210,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,245,1180x48
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=616,249,408x40
    - "" id=messageCell.assistantHeader(uuid4) frame=0,301,1180x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=140,305,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,334,1180x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=140,336,900x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=140,340,299x20
    - "" id=messageCell.assistantFooter(uuid4) frame=0,367,1180x0
    - "" id=assistantFooter frame=0,367,1180x0
    - "" frame=156,685,868x20
    - "Resize input box" frame=560,657,60x33
    - "Add attachment" id=chat.composer.attach traits=button frame=152,720,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=920,720,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=980,720,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,1180x54
    - "Change model" value="<model>" traits=button frame=565,65,49x38
    - "More options" id=ellipsis traits=button frame=1126,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,1180x820
    ## wide-tool-running
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,1180x48
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=613,120,411x40
    - "" id=messageCell.assistantHeader(uuid1) frame=0,172,1180x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=140,176,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,204,1180x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=140,206,900x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=140,210,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,245,1180x48
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=616,249,408x40
    - "" id=messageCell.assistantHeader(uuid4) frame=0,301,1180x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=140,305,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,334,1180x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=140,336,900x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=140,340,299x20
    - "" id=messageCell.assistantHeader(uuid6) frame=0,375,1180x24
    - "Open Soul settings" id=assistantHeader.uuid6 traits=button,text frame=140,379,71x20
    - "" id=messageCell.assistantBlock(uuid6, uuid7) frame=0,407,1180x33
    - "" value="Running the build" id=assistantTextBlock traits=text frame=140,409,900x29
    - "" value="Running the build" traits=text frame=140,413,131x20
    - "" id=messageCell.assistantBlock(uuid6, uuid8) frame=0,448,1180x36
    - "make" value="Running" id=assistantShellBlock traits=button,text frame=178,458,33x16
    - "Stop" id=assistantShellBlock traits=button frame=217,454,24x24
    - "" id=messageCell.assistantFooter(uuid6) frame=0,492,1180x0
    - "" id=assistantFooter frame=0,492,1180x0
    - "" frame=156,685,868x20
    - "$ make" traits=text frame=154,600,22x7
    - "building…" traits=text frame=154,608,22x5
    - "<progress>" value="1" traits=updates frame=260,636,12x12
    - "make" traits=text frame=276,634,33x16
    - "CPU #%  MEM #" traits=text
    - "Resize input box" frame=560,657,60x33
    - "Add attachment" id=chat.composer.attach traits=button frame=152,720,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=920,720,48x48
    - "Stop generating" id=chat.composer.stop traits=button frame=980,720,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,1180x54
    - "Change model" value="<model>" traits=button frame=565,65,49x38
    - "More options" id=ellipsis traits=button frame=1126,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,1180x820
    ## wide-docked-computer
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,637x48
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=210,120,411x40
    - "" id=messageCell.assistantHeader(uuid1) frame=0,172,637x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,176,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,204,637x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,206,605x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,210,302x20
    - "" id=messageCell.wholeMessage(uuid3) frame=0,245,637x48
    - "Question 1: what should I pack for a weekend hike?" id=userMessage traits=text frame=213,249,408x40
    - "" id=messageCell.assistantHeader(uuid4) frame=0,301,637x24
    - "Open Soul settings" id=assistantHeader.uuid4 traits=button,text frame=16,305,71x20
    - "" id=messageCell.assistantBlock(uuid4, uuid5) frame=0,334,637x33
    - "" value="Answer 1. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,336,605x29
    - "" value="Answer 1. Bring water, layers and a map." traits=text frame=16,340,299x20
    - "" id=messageCell.assistantHeader(uuid6) frame=0,375,637x24
    - "Open Soul settings" id=assistantHeader.uuid6 traits=button,text frame=16,379,71x20
    - "" id=messageCell.assistantBlock(uuid6, uuid7) frame=0,407,637x33
    - "" value="Running the build" id=assistantTextBlock traits=text frame=16,409,605x29
    - "" value="Running the build" traits=text frame=16,413,131x20
    - "" id=messageCell.assistantBlock(uuid6, uuid8) frame=0,448,637x36
    - "make" value="Running" id=assistantShellBlock traits=button,text frame=54,458,33x16
    - "Stop" id=assistantShellBlock traits=button frame=93,454,24x24
    - "" id=messageCell.assistantFooter(uuid6) frame=0,492,637x0
    - "" id=assistantFooter frame=0,492,637x0
    - "" frame=28,685,581x20
    - "" id=Senko Computer pane frame=649,192,519x471
    - "$ make" traits=text frame=675,218,48x16
    - "building…" traits=text frame=675,234,72x16
    - "CPU #%" traits=text
    - "MEM #" traits=text
    - "$ make" traits=text frame=26,600,22x7
    - "building…" traits=text frame=26,608,22x5
    - "<progress>" value="1" traits=updates frame=132,636,12x12
    - "make" traits=text frame=148,634,33x16
    - "CPU #%  MEM #" traits=text
    - "Resize input box" frame=288,657,60x33
    - "Add attachment" id=chat.composer.attach traits=button frame=24,720,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=505,720,48x48
    - "Stop generating" id=chat.composer.stop traits=button frame=565,720,48x48
    - "Computer" id=Senko Computer pane traits=image frame=667,151,20x17
    - "Computer" id=Senko Computer pane traits=text frame=699,150,80x20
    - "Open terminal" id=Senko Computer pane traits=button frame=1069,153,14x14
    - "Close <model> Computer" id=Senko Computer pane traits=button
    - "<progress>" value="1" id=Senko Computer pane traits=updates frame=668,684,14x14
    - "Terminal" id=Senko Computer pane traits=text frame=693,673,62x18
    - "make" id=Senko Computer pane traits=text frame=693,692,33x16
    - "Previous step" id=Senko Computer pane traits=button,disabled frame=673,722,48x48
    - "Live" id=Senko Computer pane traits=text frame=901,738,25x16
    - "Next step" id=Senko Computer pane traits=button,disabled frame=1096,722,48x48
    - "" id=_TtGC7SwiftUI32NavigationStackHosting frame=0,62,1180x54
    - "Change model" value="<model>" traits=button frame=565,65,49x38
    - "More options" id=ellipsis traits=button frame=1126,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,1180x820
    docked pane: true
    docked pane after close: false

    """#

    static let chatOptionsPages = #"""
    ## options-chat-details
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI29PresentationHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "Skills" traits=button frame=23,411,343x75
    - "Connected services" traits=button frame=23,485,343x75
    - "Memory" traits=button frame=23,560,343x75
    - "Usage" traits=button frame=23,668,343x75
    - "" id=Chat details frame=8,325,374x52
    - "Chat details" traits=header frame=149,336,91x20
    - "" id=BackButton frame=23,325,42x42
    - "Back" traits=button,disabled frame=23,335,42x22
    - "Back" id=chevron.backward traits=image frame=36,335,16x22
    - "Chat options" id=BackButton traits=button frame=23,325,42x42
    - "Toolbar" id=Toolbar frame=8,310,374x526
    - "Sheet Grabber" value="Half screen" traits=button frame=147,306,96x23
    ## token-usage
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI29PresentationHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "Context" traits=header,text frame=23,302,343x39
    - "Context Used" traits=text frame=40,356,137x19
    - "0" traits=text frame=341,356,10x19
    - "Context Window" traits=text frame=40,406,157x19
    - "65.5K" traits=text frame=307,406,44x19
    - "Tokens (Session Total)" traits=header,text frame=23,458,343x39
    - "Input (incl. cache)" traits=text frame=40,511,168x21
    - "0" traits=text frame=341,512,10x19
    - "Output" traits=text frame=40,561,88x21
    - "0" traits=text frame=341,562,10x19
    - "Cache (Session Total)" traits=header,text frame=23,613,343x39
    - "Cache Read" traits=text frame=37,666,128x21
    - "0" traits=text frame=341,667,10x19
    - "Cache Write" traits=text frame=41,715,125x24
    - "0" traits=text frame=341,717,10x19
    - "Speed" traits=header,text frame=23,768,343x39
    - "Output Speed" traits=text frame=40,822,139x21
    - "—" traits=text frame=337,822,14x19
    - "" id=Session Token Usage frame=8,251,374x52
    - "Session Token Usage" traits=header frame=114,262,162x20
    - "Done" traits=button frame=301,255,62x35
    - "Toolbar" id=Toolbar frame=8,235,374x601
    - "Sheet Grabber" value="Expanded" traits=button frame=147,232,96x23
    ## options-advanced
    - "" id=messageCell.wholeMessage(uuid0) frame=0,116,390x68
    - "Question 0: what should I pack for a weekend hike?" id=userMessage traits=text frame=76,120,298x60
    - "" id=messageCell.assistantHeader(uuid1) frame=0,192,390x24
    - "Open Soul settings" id=assistantHeader.uuid1 traits=button,text frame=16,196,71x20
    - "" id=messageCell.assistantBlock(uuid1, uuid2) frame=0,224,390x33
    - "" value="Answer 0. Bring water, layers and a map." id=assistantTextBlock traits=text frame=16,226,358x29
    - "" value="Answer 0. Bring water, layers and a map." traits=text frame=16,230,302x20
    - "" id=messageCell.assistantFooter(uuid1) frame=0,257,390x0
    - "" id=assistantFooter frame=0,257,390x0
    - "" frame=28,739,334x20
    - "Add attachment" id=chat.composer.attach traits=button frame=24,774,48x48
    - "Voice input" id=chat.composer.mic traits=button,image frame=258,774,48x48
    - "Send" id=chat.composer.send traits=button,disabled frame=318,774,48x48
    - "" id=_TtGC7SwiftUI29PresentationHosting frame=0,62,390x54
    - "Change model" value="<model>" traits=button frame=170,65,49x38
    - "More options" id=ellipsis traits=button frame=340,66,24x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "dismiss popup" id=PopoverDismissRegion frame=-390,-844,1170x2532
    - "Compact messages" traits=button frame=23,411,343x75
    - "Summarize older messages to free up room in the conversation." traits=text frame=23,485,343x44
    - "Diagnostics" traits=header,text frame=23,529,343x39
    - "Copy requests" traits=button frame=23,568,343x75
    - "Copy session data" traits=button frame=23,643,343x75
    - "" id=Advanced frame=8,325,374x52
    - "Advanced" traits=header frame=157,336,76x20
    - "" id=BackButton frame=23,325,42x42
    - "Back" traits=button,disabled frame=23,335,42x22
    - "Back" id=chevron.backward traits=image frame=36,335,16x22
    - "Chat options" id=BackButton traits=button frame=23,325,42x42
    - "Toolbar" id=Toolbar frame=8,310,374x526
    - "Sheet Grabber" value="Half screen" traits=button frame=147,306,96x23
    ## compact-summary
    - "" value="Earlier: packing list for a weekend hike, two turns." traits=text frame=16,124,319x17
    - "Revert Compact" traits=button frame=128,808,136x18
    - "Close" id=xmark traits=button
    - "" id=Compact Summary frame=0,62,390x54
    - "Compact Summary" traits=header frame=118,74,153x21
    - "Copy" id=doc.on.doc.fill traits=button frame=22,66,32x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    ## compact-revert-alert
    - "" value="Earlier: packing list for a weekend hike, two turns." traits=text frame=16,124,319x17
    - "Revert Compact" traits=button frame=128,808,136x18
    - "Close" id=xmark traits=button
    - "" id=Compact Summary frame=0,62,390x54
    - "Compact Summary" traits=header frame=118,74,153x21
    - "Copy" id=doc.on.doc.fill traits=button frame=22,66,32x36
    - "Toolbar" id=Toolbar frame=0,0,390x844
    - "Revert this compact?" traits=text frame=65,337,260x20
    - "The summary will be discarded and the messages it covered will become active aga…"(len=217,h=8013839d440e69a0) traits=text frame=65,365,260x138
    - "Revert" traits=button frame=199,523,140x48
    - "Revert" traits=button frame=199,523,140x48
    - "Revert" traits=text frame=244,537,51x20
    - "Cancel" traits=button frame=51,523,140x48
    - "Cancel" traits=button frame=51,523,140x48
    - "Cancel" traits=text frame=94,537,54x20

    """#
}
