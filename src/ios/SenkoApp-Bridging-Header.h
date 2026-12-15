#pragma once

// Cryptographic and runtime interfaces used by Swift callers.
#import <CommonCrypto/CommonKeyDerivation.h>
#import "Terminal/RuntimeHostServices.h"
#import "FFmpegRuntime.h"

// Foundation, text layout and segmentation adapters.
#import "PreferenceSwitch.h"
#import "NativeExceptionBoundary.h"
#import "TextContainerLayoutGuard.h"
#import "SenkoWordDictionary.h"

#if DEBUG
#import "AutoTouch.h"
#import "HangDetector.h"
#import "AttributeQueryRecorder.h"
#endif
