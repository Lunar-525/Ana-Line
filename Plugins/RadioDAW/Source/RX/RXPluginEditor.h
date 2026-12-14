#pragma once

#include "AnaLineLookAndFeel.h"
#include "RXPluginProcessor.h"
#include <juce_gui_extra/juce_gui_extra.h>
#include <memory>

class AnaLineRadioRXEditor : public juce::AudioProcessorEditor, private juce::Timer {
public:
    explicit AnaLineRadioRXEditor(AnaLineRadioRXProcessor& processor);
    ~AnaLineRadioRXEditor() override;

    void paint(juce::Graphics& g) override;
    void resized() override;

private:
    void timerCallback() override;

    AnaLineRadioRXProcessor& processor_;
    analine::AnaLineLookAndFeel lookAndFeel_;

    juce::ComboBox slotBox_, modeBox_;
    juce::ToggleButton powerBtn_{ "ON" };
    juce::ToggleButton overloadBtn_{ "OVERLOAD" };
    juce::TextButton pullBtn_{ "PULL HOST" };
    juce::TextButton pushBtn_{ "PUSH ALL" };

    std::unique_ptr<analine::AnaLineBarSlider> coarseBar_, fineBar_, rfGainBar_, outGainBar_;
    std::unique_ptr<analine::AnaLineBarSlider> nfBar_, posXBar_, posYBar_, heightBar_;

    std::unique_ptr<juce::AudioProcessorValueTreeState::ComboBoxAttachment> slotAtt_, modeAtt_;
    std::unique_ptr<juce::AudioProcessorValueTreeState::ButtonAttachment> powerAtt_, overloadAtt_;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR(AnaLineRadioRXEditor)
};
