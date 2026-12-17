#import "SenkoWordDictionary.h"
#include "cppjieba/DictTrie.hpp"
#include "cppjieba/HMMModel.hpp"
#include "cppjieba/MixSegment.hpp"
#include "cppjieba/QuerySegment.hpp"
#include <memory>
#include <mutex>

namespace {
struct Dictionaries {
    std::unique_ptr<cppjieba::DictTrie> vocabulary;
    std::unique_ptr<cppjieba::HMMModel> model;
    std::unique_ptr<cppjieba::MixSegment> ordinary;
    std::unique_ptr<cppjieba::QuerySegment> search;
};

Dictionaries &sharedDictionaries() {
    static Dictionaries dictionaries;
    static std::once_flag loaded;
    std::call_once(loaded, [&] {
        @autoreleasepool {
            NSBundle *owner = [NSBundle bundleForClass:SenkoWordDictionary.class];
            NSMutableArray<NSString *> *tempFiles = [NSMutableArray array];
            NSString *(^resource)(NSString *) = ^NSString *(NSString *name) {
                NSString *xzName = [name stringByAppendingString:@".utf8"];
                NSString *xzPath = [owner pathForResource:xzName ofType:@"xz"] ?: [NSBundle.mainBundle pathForResource:xzName ofType:@"xz"];
                if (xzPath) {
                    NSData *compressed = [NSData dataWithContentsOfFile:xzPath];
                    NSError *err = nil;
                    NSData *raw = [compressed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:&err];
                    if (raw && !err) {
                        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                                         [NSString stringWithFormat:@"senko-%@-%@.utf8", name, NSUUID.UUID.UUIDString]];
                        if ([raw writeToFile:tmp atomically:YES]) {
                            [tempFiles addObject:tmp];
                            return tmp;
                        }
                    }
                }
                return [owner pathForResource:name ofType:@"utf8"] ?: [NSBundle.mainBundle pathForResource:name ofType:@"utf8"];
            };
            NSString *words = resource(@"jieba.dict");
            NSString *model = resource(@"hmm_model");
            if (words && model) {
                try {
                    auto vocabulary = std::make_unique<cppjieba::DictTrie>(words.fileSystemRepresentation);
                    auto hmm = std::make_unique<cppjieba::HMMModel>(model.fileSystemRepresentation);
                    auto ordinary = std::make_unique<cppjieba::MixSegment>(vocabulary.get(), hmm.get());
                    auto search = std::make_unique<cppjieba::QuerySegment>(vocabulary.get(), hmm.get());
                    dictionaries.vocabulary = std::move(vocabulary);
                    dictionaries.model = std::move(hmm);
                    dictionaries.ordinary = std::move(ordinary);
                    dictionaries.search = std::move(search);
                } catch (const std::exception &) {
                    NSLog(@"Word dictionaries could not be initialized.");
                }
            }
            for (NSString *tmp in tempFiles) {
                [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
            }
        }
    });
    return dictionaries;
}

std::string bytesOf(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return data.length ? std::string(static_cast<const char *>(data.bytes), data.length) : std::string();
}

NSString *stringOf(const std::string &text) {
    return [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
}
}

@implementation SenkoWordDictionary
+ (BOOL)isAvailable { return sharedDictionaries().ordinary != nullptr; }

+ (NSArray<NSString *> *)wordsInText:(NSString *)text search:(BOOL)search {
    auto &dictionaries = sharedDictionaries();
    if (!dictionaries.ordinary) return @[];
    std::vector<std::string> words;
    const auto input = bytesOf(text);
    if (search) dictionaries.search->Cut(input, words, true);
    else dictionaries.ordinary->Cut(input, words, true);
    NSMutableArray<NSString *> *result = [NSMutableArray arrayWithCapacity:words.size()];
    for (const auto &word : words) {
        NSString *value = stringOf(word);
        if (value) [result addObject:value];
    }
    return result;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)tagsInText:(NSString *)text {
    auto &dictionaries = sharedDictionaries();
    if (!dictionaries.ordinary) return @[];
    std::vector<std::pair<std::string, std::string>> tags;
    dictionaries.ordinary->Tag(bytesOf(text), tags);
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *result = [NSMutableArray arrayWithCapacity:tags.size()];
    for (const auto &entry : tags) {
        NSString *word = stringOf(entry.first);
        NSString *tag = stringOf(entry.second);
        if (word && tag) [result addObject:@{@"token":word, @"tag":tag}];
    }
    return result;
}
@end
