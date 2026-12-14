#pragma once

#include "DAWBridgeClient.h"
#include "RadioParameterMap.h"
#include <juce_audio_processors/juce_audio_processors.h>
#include <atomic>

class AnaLineRadioRXProcessor : public juce::AudioProcessor {
public:
    AnaLineRadioRXProcessor();
    ~AnaLineRadioRXProcessor() override;

    void prepareToPlay(double sampleRate, int samplesPerBlock) override;
    void releaseResources() override;
    bool isBusesLayoutSupported(const BusesLayout& layouts) const override;
    void processBlock(juce::AudioBuffer<float>&, juce::MidiBuffer&) override;

    juce::AudioProcessorEditor* createEditor() override;
    bool hasEditor() const override { return true; }

    const juce::String getName() const override { return "AnaLine Radio RX"; }
    bool acceptsMidi() const override { return true; }
    bool producesMidi() const override { return false; }
    bool isMidiEffect() const override { return false; }
    double getTailLengthSeconds() const override { return 0.0; }

    int getNumPrograms() override { return 1; }
    int getCurrentProgram() override { return 0; }
    void setCurrentProgram(int) override {}
    const juce::String getProgramName(int) override { return {}; }
    void changeProgramName(int, const juce::String&) override {}

    void getStateInformation(juce::MemoryBlock& destData) override;
    void setStateInformation(const void* data, int sizeInBytes) override;

    juce::AudioProcessorValueTreeState apvts;

    // UI telemetry helpers (lock-free)
    bool isHostAlive() const noexcept { return bridge_.isHostAlive(); }
    bool isHostDAWModeActive() const noexcept { return bridge_.isHostDAWModeActive(); }
    bool isHostEngineRunning() const noexcept { return bridge_.isHostEngineRunning(); }
    float outputPeakDB() const noexcept { return outputPeakDB_.load(std::memory_order_relaxed); }
    bool hostOverloaded() const noexcept { return hostOverloaded_.load(std::memory_order_relaxed); }
    int activeSlotIndex() const noexcept { return currentSlot_.load(std::memory_order_relaxed); }
    double effectiveTuningMHz() const noexcept;

    void pushAllParametersToHost() noexcept { sync_.markAllDirty(); }
    void pullFromHostMirror();

private:
    analine::DAWBridgeClient bridge_;
    analine::StereoResampler resampler_;
    analine::RXAutomationSync sync_;

    std::atomic<float>* slotParam_ = nullptr;
    std::atomic<float>* outputGainParam_ = nullptr;
    std::atomic<float>* coarseMHzParam_ = nullptr;
    std::atomic<float>* fineKHzParam_ = nullptr;

    std::atomic<int> currentSlot_{ 0 };
    std::atomic<float> outputPeakDB_{ -100.0f };
    std::atomic<bool> hostOverloaded_{ false };
    int lastSlot_ = -1;
    int64_t localReadPos_ = 0;
    bool wasOffline_ = false;
    double currentSampleRate_ = 48000.0;
    int currentBlockSize_ = 512;
    juce::SmoothedValue<float, juce::ValueSmoothingTypes::Linear> outputGainSmoother_{ 1.0f };

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(AnaLineRadioRXProcessor)
};
