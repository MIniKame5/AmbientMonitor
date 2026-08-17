#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AMAudioEngine : NSObject

@property (atomic, readonly) BOOL running;
@property (atomic, readonly) double sampleRate;
@property (atomic, readonly) UInt32 bufferFrames;
@property (atomic, readonly) double estimatedLatencyMilliseconds;
@property (atomic, readonly) uint64_t xrunCount;
@property (atomic, readonly) float inputLevel;
@property (atomic, readonly, copy) NSString *activeInputName;
@property (atomic, readonly, copy) NSString *activeOutputName;

- (NSArray<NSDictionary<NSString *, id> *> *)inputDevices;
- (NSArray<NSDictionary<NSString *, id> *> *)outputDevices;
- (nullable NSString *)defaultInputUID;
- (nullable NSString *)defaultOutputUID;
- (nullable NSString *)builtInMicrophoneUID;
- (BOOL)isSpeakerOutputUID:(NSString *)uid;
- (BOOL)startWithInputUID:(NSString *)inputUID
                outputUID:(NSString *)outputUID
                  gainDB:(float)gainDB
                    error:(NSError **)error;
- (void)setGainDB:(float)gainDB;
- (void)stop;

@end

NS_ASSUME_NONNULL_END

