#pragma once

#include "AnaLineLookAndFeel.h"
#include "TXPluginProcessor.h"
#include <juce_gui_extra/juce_gui_extra.h>
#include <memory>

class AnaLineRadioTXEditor : public juce::AudioProcessorEditor, private juce::Timer {
public:
    explicit AnaLineRadioTXEditor(AnaLineRadioTXProcessor& processor);
    ~AnaLineRadioTXEditor() override;

    void paint(juce::Graphics& g) override;
    void resized() override;

private:
    void timerCallback() override;

    AnaLineRadioTXProcessor& processor_;
    analine::AnaLineLookAndFeel lookAndFeel_;

    juce::ComboBox slotBox_, modeBox_;
    juce::ToggleButton powerBtn_{ "ON" };
    juce::ToggleButton muteDryBtn_{ "MUTE DRY" };
    juce::TextButton pullBtn_{ "PULL HOST" };
    juce::TextButton pushBtn_{ "PUSH ALL" };

    std::unique_ptr<analine::AnaLineBarSlider> coarseBar_, fineBar_, powerBar_, gainBar_;
    std::unique_ptr<analine::AnaLineBarSlider> posXBar_, posYBar_, heightBar_, azimBar_;

    std::unique_ptr<juce::AudioProcessorValueTreeState::ComboBoxAttachment> slotAtt_, modeAtt_;
    std::unique_ptr<juce::AudioProcessorValueTreeState::ButtonAttachment> powerAtt_, muteDryAtt_;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(AnaLineRadioTXEditor)
};
