#import "AudioEngine.h"
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <unistd.h>
#include <vector>

static NSString *AMErrorDomain = @"io.github.aispace-yamamoto.AmbientMonitor.Audio";

static AudioObjectPropertyAddress Address(AudioObjectPropertySelector selector,
                                          AudioObjectPropertyScope scope,
                                          AudioObjectPropertyElement element = kAudioObjectPropertyElementMain) {
    return { selector, scope, element };
}

template <typename T>
static bool ReadProperty(AudioObjectID object, AudioObjectPropertyAddress address, T &value) {
    UInt32 size = sizeof(T);
    return AudioObjectGetPropertyData(object, &address, 0, nullptr, &size, &value) == noErr;
}

static NSString *ReadString(AudioObjectID object, AudioObjectPropertySelector selector) {
    CFStringRef value = nullptr;
    UInt32 size = sizeof(value);
    auto address = Address(selector, kAudioObjectPropertyScopeGlobal);
    if (AudioObjectGetPropertyData(object, &address, 0, nullptr, &size, &value) != noErr || !value) return @"";
    return CFBridgingRelease(value);
}

static UInt32 ChannelCount(AudioDeviceID device, AudioObjectPropertyScope scope) {
    auto address = Address(kAudioDevicePropertyStreamConfiguration, scope);
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(device, &address, 0, nullptr, &size) != noErr || size == 0) return 0;
    std::vector<uint8_t> storage(size);
    auto *list = reinterpret_cast<AudioBufferList *>(storage.data());
    if (AudioObjectGetPropertyData(device, &address, 0, nullptr, &size, list) != noErr) return 0;
    UInt32 channels = 0;
    for (UInt32 i = 0; i < list->mNumberBuffers; ++i) channels += list->mBuffers[i].mNumberChannels;
    return channels;
}

static std::vector<AudioDeviceID> AllDevices() {
    auto address = Address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal);
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, nullptr, &size) != noErr) return {};
    std::vector<AudioDeviceID> devices(size / sizeof(AudioDeviceID));
    if (size && AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, devices.data()) != noErr) return {};
    return devices;
}

static AudioDeviceID DeviceForUID(NSString *uid) {
    AudioValueTranslation translation{};
    CFStringRef input = (__bridge CFStringRef)uid;
    AudioDeviceID device = kAudioObjectUnknown;
    translation.mInputData = &input;
    translation.mInputDataSize = sizeof(input);
    translation.mOutputData = &device;
    translation.mOutputDataSize = sizeof(device);
    UInt32 size = sizeof(translation);
    auto address = Address(kAudioHardwarePropertyDeviceForUID, kAudioObjectPropertyScopeGlobal);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, nullptr, &size, &translation) != noErr) return kAudioObjectUnknown;
    return device;
}

static NSDictionary *DeviceDictionary(AudioDeviceID device, bool input) {
    NSString *name = ReadString(device, kAudioObjectPropertyName);
    NSString *uid = ReadString(device, kAudioDevicePropertyDeviceUID);
    const AudioObjectPropertyScope scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;
    UInt32 transport = 0;
    UInt32 clockDomain = 0, bufferFrames = 0, latency = 0, safetyOffset = 0, muted = 0;
    Float64 sampleRate = 0;
    Float32 volumeScalar = -1.0f;
    AudioValueRange bufferRange{};
    ReadProperty(device, Address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal), transport);
    ReadProperty(device, Address(kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal), clockDomain);
    ReadProperty(device, Address(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal), sampleRate);
    ReadProperty(device, Address(kAudioDevicePropertyBufferFrameSize, scope), bufferFrames);
    ReadProperty(device, Address(kAudioDevicePropertyBufferFrameSizeRange, scope), bufferRange);
    ReadProperty(device, Address(kAudioDevicePropertyLatency, scope), latency);
    ReadProperty(device, Address(kAudioDevicePropertySafetyOffset, scope), safetyOffset);
    ReadProperty(device, Address(kAudioDevicePropertyVolumeScalar, scope), volumeScalar);
    ReadProperty(device, Address(kAudioDevicePropertyMute, scope), muted);
    return @{ @"id": @(device), @"uid": uid, @"name": name,
              @"channels": @(ChannelCount(device, scope)), @"transport": @(transport),
              @"clockDomain": @(clockDomain), @"sampleRate": @(sampleRate),
              @"bufferFrames": @(bufferFrames), @"bufferMin": @(bufferRange.mMinimum),
              @"bufferMax": @(bufferRange.mMaximum), @"latencyFrames": @(latency),
              @"safetyOffsetFrames": @(safetyOffset), @"volumeScalar": @(volumeScalar),
              @"muted": @(muted) };
}

static AudioStreamBasicDescription FloatFormat(double rate, UInt32 channels) {
    AudioStreamBasicDescription format{};
    format.mSampleRate = rate;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian;
    format.mBytesPerPacket = channels * sizeof(Float32);
    format.mFramesPerPacket = 1;
    format.mBytesPerFrame = channels * sizeof(Float32);
    format.mChannelsPerFrame = channels;
    format.mBitsPerChannel = 32;
    return format;
}

class MonoRingBuffer {
public:
    void prepare(size_t requested, size_t initialSilence) {
        size_t size = 1;
        while (size < requested) size <<= 1;
        data_.assign(size, 0.0f);
        mask_ = size - 1;
        read_.store(0, std::memory_order_relaxed);
        write_.store(initialSilence, std::memory_order_relaxed);
    }
    size_t write(const float *source, size_t count) {
        const uint64_t w = write_.load(std::memory_order_relaxed);
        uint64_t r = read_.load(std::memory_order_acquire);
        const size_t capacity = data_.size();
        size_t available = capacity - static_cast<size_t>(w - r);
        if (count > available) {
            r += count - available;
            read_.store(r, std::memory_order_release);
        }
        for (size_t i = 0; i < count; ++i) data_[(w + i) & mask_] = source[i];
        write_.store(w + count, std::memory_order_release);
        return std::min(count, available);
    }
    size_t read(float *destination, size_t count) {
        const uint64_t r = read_.load(std::memory_order_relaxed);
        const uint64_t w = write_.load(std::memory_order_acquire);
        const size_t available = static_cast<size_t>(w - r);
        const size_t copied = std::min(count, available);
        for (size_t i = 0; i < copied; ++i) destination[i] = data_[(r + i) & mask_];
        read_.store(r + copied, std::memory_order_release);
        return copied;
    }
    size_t available() const {
        const uint64_t r = read_.load(std::memory_order_acquire);
        const uint64_t w = write_.load(std::memory_order_acquire);
        return static_cast<size_t>(w - r);
    }
    float peek(size_t offset) const {
        const uint64_t r = read_.load(std::memory_order_acquire);
        return data_[(r + offset) & mask_];
    }
    void consume(size_t count) {
        const uint64_t r = read_.load(std::memory_order_relaxed);
        read_.store(r + count, std::memory_order_release);
    }
private:
    std::vector<float> data_;
    size_t mask_ = 0;
    alignas(64) std::atomic<uint64_t> read_{0};
    alignas(64) std::atomic<uint64_t> write_{0};
};

@interface AMAudioEngine () {
@public
    AudioComponentInstance _inputUnit;
    AudioComponentInstance _outputUnit;
    AudioDeviceID _inputDevice;
    AudioDeviceID _outputDevice;
    UInt32 _originalInputFrames;
    UInt32 _originalOutputFrames;
    Float32 _originalInputVolume;
    bool _inputVolumeChanged;
    std::vector<float> _inputScratch;
    std::vector<float> _outputScratch;
    MonoRingBuffer _ring;
    std::atomic<bool> _runningAtomic;
    std::atomic<float> _targetGain;
    std::atomic<float> _currentGain;
    std::atomic<uint64_t> _xruns;
    std::atomic<float> _level;
    std::atomic<double> _rate;
    double _inputRate;
    double _resamplePhase;
    std::atomic<UInt32> _frames;
    std::atomic<double> _latencyMS;
}
@property (atomic, readwrite, copy) NSString *activeInputName;
@property (atomic, readwrite, copy) NSString *activeOutputName;
@end

static OSStatus InputCallback(void *context, AudioUnitRenderActionFlags *flags,
                              const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                              AudioBufferList *data) {
    AMAudioEngine *engine = (__bridge AMAudioEngine *)context;
    if (!engine->_runningAtomic.load(std::memory_order_relaxed) || frames > engine->_inputScratch.size()) return noErr;
    AudioBufferList list{};
    list.mNumberBuffers = 1;
    list.mBuffers[0].mNumberChannels = 1;
    list.mBuffers[0].mDataByteSize = frames * sizeof(float);
    list.mBuffers[0].mData = engine->_inputScratch.data();
    OSStatus status = AudioUnitRender(engine->_inputUnit, flags, time, 1, frames, &list);
    if (status != noErr) { engine->_xruns.fetch_add(1, std::memory_order_relaxed); return noErr; }
    float peak = 0.0f;
    for (UInt32 i = 0; i < frames; ++i) peak = std::max(peak, std::fabs(engine->_inputScratch[i]));
    engine->_level.store(peak, std::memory_order_relaxed);
    if (engine->_ring.write(engine->_inputScratch.data(), frames) < frames) engine->_xruns.fetch_add(1, std::memory_order_relaxed);
    return noErr;
}

static OSStatus OutputCallback(void *context, AudioUnitRenderActionFlags *flags,
                               const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                               AudioBufferList *data) {
    AMAudioEngine *engine = (__bridge AMAudioEngine *)context;
    if (!data) return noErr;
    if (!engine->_runningAtomic.load(std::memory_order_relaxed) || frames > engine->_outputScratch.size()) {
        for (UInt32 b = 0; b < data->mNumberBuffers; ++b) if (data->mBuffers[b].mData) memset(data->mBuffers[b].mData, 0, data->mBuffers[b].mDataByteSize);
        return noErr;
    }
    const double nominalRatio = engine->_inputRate / engine->_rate.load(std::memory_order_relaxed);
    const size_t buffered = engine->_ring.available();
    if (std::fabs(nominalRatio - 1.0) > 0.000001) {
        const double sourcePerBlock = frames * nominalRatio;
        double ratio = nominalRatio;
        if (buffered > sourcePerBlock * 2.5) ratio *= 1.0002;
        else if (buffered < sourcePerBlock * 1.5) ratio *= 0.9998;
        const double lastPosition = engine->_resamplePhase + (frames - 1) * ratio;
        const size_t needed = static_cast<size_t>(std::floor(lastPosition)) + 2;
        if (buffered < needed) {
            std::fill(engine->_outputScratch.begin(), engine->_outputScratch.begin() + frames, 0.0f);
            engine->_xruns.fetch_add(1, std::memory_order_relaxed);
        } else {
            for (UInt32 i = 0; i < frames; ++i) {
                const double position = engine->_resamplePhase + i * ratio;
                const size_t index = static_cast<size_t>(std::floor(position));
                const float fraction = static_cast<float>(position - index);
                const float first = engine->_ring.peek(index);
                engine->_outputScratch[i] = first + (engine->_ring.peek(index + 1) - first) * fraction;
            }
            const double nextPosition = engine->_resamplePhase + frames * ratio;
            const size_t consumed = static_cast<size_t>(std::floor(nextPosition));
            engine->_resamplePhase = nextPosition - consumed;
            engine->_ring.consume(consumed);
        }
    } else {
        size_t requested = frames;
        if (buffered > frames * 5 / 2) requested = frames + 1;
        else if (buffered > 0 && buffered < frames * 3 / 2 && frames > 1) requested = frames - 1;
        size_t copied = engine->_ring.read(engine->_outputScratch.data(), requested);
        if (copied < requested) {
            std::fill(engine->_outputScratch.begin() + copied, engine->_outputScratch.begin() + frames, 0.0f);
            engine->_xruns.fetch_add(1, std::memory_order_relaxed);
        } else if (requested == frames + 1) {
            const UInt32 midpoint = frames / 2;
            for (UInt32 i = midpoint; i < frames; ++i) engine->_outputScratch[i] = engine->_outputScratch[i + 1];
        } else if (requested == frames - 1) {
            const UInt32 midpoint = frames / 2;
            for (UInt32 i = frames; i-- > midpoint;) engine->_outputScratch[i] = engine->_outputScratch[i > midpoint ? i - 1 : midpoint];
        }
    }
    float gain = engine->_currentGain.load(std::memory_order_relaxed);
    const float target = engine->_targetGain.load(std::memory_order_relaxed);
    const float step = (target - gain) / std::max<UInt32>(frames, 1);
    if (data->mNumberBuffers == 1 && data->mBuffers[0].mData) {
        float *out = static_cast<float *>(data->mBuffers[0].mData);
        UInt32 channels = std::max<UInt32>(data->mBuffers[0].mNumberChannels, 1);
        for (UInt32 i = 0; i < frames; ++i) { gain += step; float sample = std::clamp(engine->_outputScratch[i] * gain, -0.8f, 0.8f); for (UInt32 c = 0; c < channels; ++c) out[i * channels + c] = sample; }
    } else {
        for (UInt32 i = 0; i < frames; ++i) { gain += step; float sample = std::clamp(engine->_outputScratch[i] * gain, -0.8f, 0.8f); for (UInt32 b = 0; b < data->mNumberBuffers; ++b) if (data->mBuffers[b].mData) static_cast<float *>(data->mBuffers[b].mData)[i] = sample; }
    }
    engine->_currentGain.store(gain, std::memory_order_relaxed);
    return noErr;
}

static OSStatus DevicesChanged(AudioObjectID object, UInt32 count, const AudioObjectPropertyAddress *addresses, void *context) {
    AMAudioEngine *engine = (__bridge AMAudioEngine *)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!engine.running) return;
        bool inputPresent = false, outputPresent = false;
        for (AudioDeviceID device : AllDevices()) { inputPresent |= device == engine->_inputDevice; outputPresent |= device == engine->_outputDevice; }
        if (!inputPresent || !outputPresent) [engine stop];
    });
    return noErr;
}

@implementation AMAudioEngine

- (instancetype)init {
    if ((self = [super init])) {
        _inputUnit = nullptr; _outputUnit = nullptr;
        _inputDevice = kAudioObjectUnknown; _outputDevice = kAudioObjectUnknown;
        _originalInputVolume = -1.0f; _inputVolumeChanged = false;
        _runningAtomic.store(false); _targetGain.store(0); _currentGain.store(0);
        _xruns.store(0); _level.store(0); _rate.store(0); _inputRate = 0; _resamplePhase = 0; _frames.store(0); _latencyMS.store(0);
        _activeInputName = @"—"; _activeOutputName = @"—";
        auto address = Address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal);
        AudioObjectAddPropertyListener(kAudioObjectSystemObject, &address, DevicesChanged, (__bridge void *)self);
    }
    return self;
}

- (void)dealloc {
    [self stop];
    auto address = Address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal);
    AudioObjectRemovePropertyListener(kAudioObjectSystemObject, &address, DevicesChanged, (__bridge void *)self);
}

- (BOOL)running { return _runningAtomic.load(std::memory_order_relaxed); }
- (double)sampleRate { return _rate.load(std::memory_order_relaxed); }
- (UInt32)bufferFrames { return _frames.load(std::memory_order_relaxed); }
- (double)estimatedLatencyMilliseconds { return _latencyMS.load(std::memory_order_relaxed); }
- (uint64_t)xrunCount { return _xruns.load(std::memory_order_relaxed); }
- (float)inputLevel { return _level.load(std::memory_order_relaxed); }

- (NSArray<NSDictionary<NSString *,id> *> *)devicesForInput:(BOOL)input {
    NSMutableArray *result = [NSMutableArray array];
    for (AudioDeviceID device : AllDevices()) if (ChannelCount(device, input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput) > 0) [result addObject:DeviceDictionary(device, input)];
    return result;
}
- (NSArray *)inputDevices { return [self devicesForInput:YES]; }
- (NSArray *)outputDevices { return [self devicesForInput:NO]; }

- (NSString *)defaultUIDForSelector:(AudioObjectPropertySelector)selector {
    AudioDeviceID device = kAudioObjectUnknown;
    if (!ReadProperty(kAudioObjectSystemObject, Address(selector, kAudioObjectPropertyScopeGlobal), device) || device == kAudioObjectUnknown) return nil;
    return ReadString(device, kAudioDevicePropertyDeviceUID);
}
- (NSString *)defaultInputUID { return [self defaultUIDForSelector:kAudioHardwarePropertyDefaultInputDevice]; }
- (NSString *)defaultOutputUID { return [self defaultUIDForSelector:kAudioHardwarePropertyDefaultOutputDevice]; }
- (NSString *)builtInMicrophoneUID {
    NSString *fallback = nil;
    for (NSDictionary *device in self.inputDevices) {
        NSString *name = device[@"name"];
        if ([name localizedCaseInsensitiveContainsString:@"MacBook"] || [name localizedCaseInsensitiveContainsString:@"Built-in Microphone"] || [name containsString:@"内蔵マイク"]) return device[@"uid"];
        if ([device[@"transport"] unsignedIntValue] == kAudioDeviceTransportTypeBuiltIn) fallback = device[@"uid"];
    }
    return fallback ?: self.defaultInputUID;
}
- (BOOL)isSpeakerOutputUID:(NSString *)uid {
    AudioDeviceID device = DeviceForUID(uid);
    if (device == kAudioObjectUnknown) return YES;
    NSString *name = ReadString(device, kAudioObjectPropertyName);
    NSString *lower = name.lowercaseString;
    if ([lower containsString:@"headphone"] || [lower containsString:@"earphone"] || [lower containsString:@"ヘッドフォン"] || [lower containsString:@"イヤホン"] || [lower containsString:@"dac"]) return NO;
    UInt32 transport = 0;
    ReadProperty(device, Address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal), transport);
    return transport == kAudioDeviceTransportTypeBuiltIn || [lower containsString:@"speaker"] || [lower containsString:@"スピーカー"];
}

- (BOOL)setFrames:(UInt32)frames device:(AudioDeviceID)device scope:(AudioObjectPropertyScope)scope {
    auto rangeAddress = Address(kAudioDevicePropertyBufferFrameSizeRange, scope);
    AudioValueRange range{};
    if (!ReadProperty(device, rangeAddress, range)) return NO;
    if (frames < range.mMinimum || frames > range.mMaximum) return NO;
    auto address = Address(kAudioDevicePropertyBufferFrameSize, scope);
    UInt32 size = sizeof(frames);
    return AudioObjectSetPropertyData(device, &address, 0, nullptr, size, &frames) == noErr;
}

- (AudioComponentInstance)newHALUnit:(NSError **)error {
    AudioComponentDescription description{ kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponent component = AudioComponentFindNext(nullptr, &description);
    AudioComponentInstance unit = nullptr;
    OSStatus status = component ? AudioComponentInstanceNew(component, &unit) : kAudio_ParamError;
    if (status != noErr && error) *error = [NSError errorWithDomain:AMErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey:@"AUHALを作成できませんでした。"}];
    return unit;
}

- (BOOL)startWithInputUID:(NSString *)inputUID outputUID:(NSString *)outputUID gainDB:(float)gainDB error:(NSError **)error {
    [self stop];
    _inputDevice = DeviceForUID(inputUID); _outputDevice = DeviceForUID(outputUID);
    if (_inputDevice == kAudioObjectUnknown || _outputDevice == kAudioObjectUnknown) {
        if (error) *error = [NSError errorWithDomain:AMErrorDomain code:-1 userInfo:@{NSLocalizedDescriptionKey:@"選択した音声デバイスが見つかりません。"}];
        return NO;
    }
    if ([self isSpeakerOutputUID:outputUID]) {
        if (error) *error = [NSError errorWithDomain:AMErrorDomain code:-2 userInfo:@{NSLocalizedDescriptionKey:@"スピーカーへのマイク出力は安全のため開始しません。イヤホンまたはDACを選択してください。"}];
        return NO;
    }
    Float64 rate = 0;
    Float64 inputRate = 0;
    ReadProperty(_outputDevice, Address(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal), rate);
    ReadProperty(_inputDevice, Address(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal), inputRate);
    if (rate <= 0) rate = 48000;
    if (inputRate <= 0) inputRate = rate;
    ReadProperty(_inputDevice, Address(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeInput), _originalInputFrames);
    ReadProperty(_outputDevice, Address(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeOutput), _originalOutputFrames);
    _originalInputVolume = -1.0f;
    _inputVolumeChanged = false;
    if ([inputUID isEqualToString:@"BuiltInHeadphoneInputDevice"]) {
        auto volumeAddress = Address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput);
        Boolean settable = false;
        if (ReadProperty(_inputDevice, volumeAddress, _originalInputVolume) &&
            AudioObjectIsPropertySettable(_inputDevice, &volumeAddress, &settable) == noErr && settable &&
            _originalInputVolume < 0.6f) {
            Float32 boostedVolume = 0.6f;
            if (AudioObjectSetPropertyData(_inputDevice, &volumeAddress, 0, nullptr, sizeof(boostedVolume), &boostedVolume) == noErr) {
                _inputVolumeChanged = true;
            }
        }
    }
    UInt32 chosen = 128;
    for (UInt32 candidate : {14u, 16u, 32u, 64u, 128u}) {
        BOOL inputOK = [self setFrames:candidate device:_inputDevice scope:kAudioObjectPropertyScopeInput];
        BOOL outputOK = [self setFrames:candidate device:_outputDevice scope:kAudioObjectPropertyScopeOutput];
        UInt32 actualIn = 0, actualOut = 0;
        ReadProperty(_inputDevice, Address(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeInput), actualIn);
        ReadProperty(_outputDevice, Address(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeOutput), actualOut);
        if (inputOK && outputOK && actualIn <= candidate && actualOut <= candidate) { chosen = std::max(actualIn, actualOut); break; }
    }
    UInt32 finalInputFrames = 0, finalOutputFrames = 0;
    ReadProperty(_inputDevice, Address(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeInput), finalInputFrames);
    ReadProperty(_outputDevice, Address(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeOutput), finalOutputFrames);
    chosen = std::max<UInt32>(std::max(finalInputFrames, finalOutputFrames), 1);
    _inputUnit = [self newHALUnit:error]; if (!_inputUnit) return NO;
    _outputUnit = [self newHALUnit:error]; if (!_outputUnit) { [self stop]; return NO; }
    UInt32 one = 1, zero = 0;
    OSStatus status = noErr;
    status |= AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, sizeof(one));
    status |= AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &zero, sizeof(zero));
    status |= AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &_inputDevice, sizeof(_inputDevice));
    status |= AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &zero, sizeof(zero));
    status |= AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, sizeof(one));
    status |= AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &_outputDevice, sizeof(_outputDevice));
    AudioStreamBasicDescription mono = FloatFormat(inputRate, 1), stereo = FloatFormat(rate, 2);
    status |= AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &mono, sizeof(mono));
    status |= AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &stereo, sizeof(stereo));
    AURenderCallbackStruct inputCallback{ InputCallback, (__bridge void *)self };
    AURenderCallbackStruct outputCallback{ OutputCallback, (__bridge void *)self };
    status |= AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &inputCallback, sizeof(inputCallback));
    status |= AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &outputCallback, sizeof(outputCallback));
    if (status != noErr || AudioUnitInitialize(_inputUnit) != noErr || AudioUnitInitialize(_outputUnit) != noErr) {
        if (error) *error = [NSError errorWithDomain:AMErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey:@"音声デバイスを低遅延形式で初期化できませんでした。"}];
        [self stop]; return NO;
    }
    UInt32 maxFrames = std::max<UInt32>(chosen * 8, 4096);
    const size_t rateConversionCushion = std::fabs(inputRate - rate) > 0.5 ? static_cast<size_t>(std::ceil(chosen * inputRate / rate)) : 0;
    _inputScratch.assign(maxFrames + 1, 0); _outputScratch.assign(maxFrames + 1, 0); _ring.prepare(maxFrames * 4, rateConversionCushion);
    _xruns.store(0); _level.store(0); _rate.store(rate); _inputRate = inputRate; _resamplePhase = 0; _frames.store(chosen);
    _targetGain.store(std::pow(10.0f, gainDB / 20.0f)); _currentGain.store(0);
    UInt32 inputLatency = 0, outputLatency = 0, inputSafety = 0, outputSafety = 0;
    ReadProperty(_inputDevice, Address(kAudioDevicePropertyLatency, kAudioObjectPropertyScopeInput), inputLatency);
    ReadProperty(_outputDevice, Address(kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput), outputLatency);
    ReadProperty(_inputDevice, Address(kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeInput), inputSafety);
    ReadProperty(_outputDevice, Address(kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeOutput), outputSafety);
    _latencyMS.store(1000.0 * ((inputLatency + inputSafety + chosen + rateConversionCushion) / inputRate + (outputLatency + outputSafety + chosen) / rate));
    self.activeInputName = ReadString(_inputDevice, kAudioObjectPropertyName);
    self.activeOutputName = ReadString(_outputDevice, kAudioObjectPropertyName);
    _runningAtomic.store(true, std::memory_order_release);
    if (AudioOutputUnitStart(_inputUnit) != noErr || AudioOutputUnitStart(_outputUnit) != noErr) {
        if (error) *error = [NSError errorWithDomain:AMErrorDomain code:-3 userInfo:@{NSLocalizedDescriptionKey:@"音声コールバックを開始できませんでした。"}];
        [self stop]; return NO;
    }
    return YES;
}

- (void)setGainDB:(float)gainDB { _targetGain.store(std::pow(10.0f, gainDB / 20.0f), std::memory_order_relaxed); }
- (void)stop {
    _targetGain.store(0, std::memory_order_relaxed);
    if (_runningAtomic.load(std::memory_order_acquire) && _outputUnit) usleep(20000);
    _runningAtomic.store(false, std::memory_order_release);
    if (_inputUnit) { AudioOutputUnitStop(_inputUnit); AudioUnitUninitialize(_inputUnit); AudioComponentInstanceDispose(_inputUnit); _inputUnit = nullptr; }
    if (_outputUnit) { AudioOutputUnitStop(_outputUnit); AudioUnitUninitialize(_outputUnit); AudioComponentInstanceDispose(_outputUnit); _outputUnit = nullptr; }
    if (_inputDevice != kAudioObjectUnknown && _originalInputFrames) [self setFrames:_originalInputFrames device:_inputDevice scope:kAudioObjectPropertyScopeInput];
    if (_outputDevice != kAudioObjectUnknown && _originalOutputFrames) [self setFrames:_originalOutputFrames device:_outputDevice scope:kAudioObjectPropertyScopeOutput];
    if (_inputDevice != kAudioObjectUnknown && _inputVolumeChanged && _originalInputVolume >= 0.0f) {
        auto volumeAddress = Address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput);
        AudioObjectSetPropertyData(_inputDevice, &volumeAddress, 0, nullptr, sizeof(_originalInputVolume), &_originalInputVolume);
    }
    _inputVolumeChanged = false;
    _inputDevice = kAudioObjectUnknown; _outputDevice = kAudioObjectUnknown;
    _level.store(0); self.activeInputName = @"—"; self.activeOutputName = @"—";
}

@end
