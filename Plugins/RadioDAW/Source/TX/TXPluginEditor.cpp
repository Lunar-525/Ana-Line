#include "TXPluginEditor.h"

AnaLineRadioTXEditor::AnaLineRadioTXEditor(AnaLineRadioTXProcessor& p)
    : AudioProcessorEditor(&p), processor_(p) {
    setLookAndFeel(&lookAndFeel_);

    slotBox_.addItemList(analine::txSlotChoices(), 1);
    modeBox_.addItemList(analine::radioModeChoices(), 1);
    addAndMakeVisible(slotBox_);
    addAndMakeVisible(modeBox_);

    powerBtn_.setColour(juce::ToggleButton::tickColourId, analine::Palette::radioAccent);
    muteDryBtn_.setColour(juce::ToggleButton::tickColourId, analine::Palette::goldAccent);
    addAndMakeVisible(powerBtn_);
    addAndMakeVisible(muteDryBtn_);
    addAndMakeVisible(pullBtn_);
    addAndMakeVisible(pushBtn_);

    pullBtn_.onClick = [this] { processor_.pullFromHostMirror(); };
    pushBtn_.onClick = [this] { processor_.pushAllParametersToHost(); };

    auto& apvts = processor_.apvts;
    slotAtt_ = std::make_unique<juce::AudioProcessorValueTreeState::ComboBoxAttachment>(apvts, "slot", slotBox_);
    modeAtt_ = std::make_unique<juce::AudioProcessorValueTreeState::ComboBoxAttachment>(apvts, "mode", modeBox_);
    powerAtt_ = std::make_unique<juce::AudioProcessorValueTreeState::ButtonAttachment>(apvts, "enabled", powerBtn_);
    muteDryAtt_ = std::make_unique<juce::AudioProcessorValueTreeState::ButtonAttachment>(apvts, "muteDry", muteDryBtn_);

    coarseBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "carrierCoarseMHz", "CARRIER COARSE",
        [](float v) { return juce::String::formatted("%.3f MHz", v); }, false, analine::Palette::radioAccent);
    fineBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "carrierFineKHz", "FINE OFFSET",
        [](float v) { return juce::String::formatted("%+.2f kHz", v); }, true, analine::Palette::radioAccent);
    powerBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "powerDBm", "TX POWER",
        [](float v) { return juce::String::formatted("%.1f dBm", v); }, false, analine::Palette::radioAccent);
    gainBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "inputGainDB", "DAW INPUT GAIN",
        [](float v) { return juce::String::formatted("%+.1f dB", v); }, true, analine::Palette::goldAccent);
    posXBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "posXKm", "POSITION X",
        [](float v) { return juce::String::formatted("%+.2f km", v); }, true, analine::Palette::radioAccent);
    posYBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "posYKm", "POSITION Y",
        [](float v) { return juce::String::formatted("%+.2f km", v); }, true, analine::Palette::radioAccent);
    heightBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "heightM", "ANTENNA HEIGHT",
        [](float v) { return juce::String::formatted("%.0f m", v); }, false, analine::Palette::radioAccent);
    azimBar_ = std::make_unique<analine::AnaLineBarSlider>(
        apvts, "antAzimuthDeg", "ANTENNA AZIMUTH",
        [](float v) { return juce::String::formatted("%.0f deg", v); }, false, analine::Palette::radioAccent);

    for (auto* bar : { coarseBar_.get(), fineBar_.get(), powerBar_.get(), gainBar_.get(),
                       posXBar_.get(), posYBar_.get(), heightBar_.get(), azimBar_.get() }) {
        addAndMakeVisible(bar);
    }

    setSize(520, 316);
    startTimerHz(20);
}

AnaLineRadioTXEditor::~AnaLineRadioTXEditor() {
    stopTimer();
    setLookAndFeel(nullptr);
}

void AnaLineRadioTXEditor::paint(juce::Graphics& g) {
    using namespace analine;
    g.fillAll(Palette::background);

    // Outer recessed AnaLine instrument housing
    auto frame = getLocalBounds().reduced(6);
    g.setColour(Palette::panel);
    g.fillRect(frame);
    g.setColour(Palette::border);
    g.drawRect(frame, 1.0f);

    // Top bar (AnaLine WorkspaceHeader style)
    auto header = frame.removeFromTop(34);
    g.setColour(Palette::well);
    g.fillRect(header);
    g.setColour(Palette::border);
    g.drawHorizontalLine(header.getBottom() - 1, static_cast<float>(header.getX()), static_cast<float>(header.getRight()));

    drawAnaLineHeaderBrand(g, header.withTrimmedLeft(10), "RADIO TX");

    // Live DAW Link status pill
    const bool alive = processor_.isHostAlive();
    const bool dawActive = processor_.isHostDAWModeActive();
    const bool running = processor_.isHostEngineRunning();
    juce::Colour statusCol = Palette::alertRed;
    juce::String statusTxt = "OFFLINE";
    if (alive && dawActive && running) {
        statusCol = Palette::linkGreen;
        statusTxt = "LINKED 48k";
    } else if (alive && dawActive) {
        statusCol = Palette::warnAmber;
        statusTxt = "HOST PAUSED";
    } else if (alive) {
        statusCol = Palette::warnAmber;
        statusTxt = "SET DAW MODE";
    }

    auto statusPill = juce::Rectangle<int>(header.getX() + 186, header.getY() + 8, 118, 18);
    g.setColour(statusCol.withAlpha(0.14f));
    g.fillRect(statusPill);
    g.setColour(statusCol.withAlpha(0.65f));
    g.drawRect(statusPill.toFloat(), 0.75f);
    g.setColour(statusCol);
    g.fillRect(statusPill.getX() + 6, statusPill.getY() + 6, 5, 5);
    g.setFont(monoFont(8.5f, true));
    g.drawText(statusTxt, statusPill.withTrimmedLeft(16), juce::Justification::centredLeft, false);

    // VFO Frequency Readout + Peak Meter Strip
    auto vfoBar = juce::Rectangle<int>(frame.getX() + 10, header.getBottom() + 8, frame.getWidth() - 20, 34);
    g.setColour(Palette::well);
    g.fillRect(vfoBar);
    g.setColour(Palette::borderHi);
    g.drawRect(vfoBar.toFloat(), 0.75f);

    g.setFont(monoFont(9.0f, true));
    g.setColour(Palette::muted);
    g.drawText(juce::String::formatted("CH%02d", processor_.activeSlotIndex() + 1),
               vfoBar.getX() + 10, vfoBar.getY(), 36, vfoBar.getHeight(), juce::Justification::centredLeft, false);

    g.setFont(monoFont(17.5f, true));
    g.setColour(Palette::radioAccent);
    g.drawText(juce::String::formatted("%.4f", processor_.effectiveCarrierMHz()),
               vfoBar.getX() + 48, vfoBar.getY(), 140, vfoBar.getHeight(), juce::Justification::centredLeft, false);

    g.setFont(monoFont(9.5f, true));
    g.setColour(Palette::muted);
    g.drawText("MHz", vfoBar.getX() + 168, vfoBar.getY() + 4, 34, vfoBar.getHeight() - 4, juce::Justification::centredLeft, false);

    // Segmented input meter + dBFS readout
    const float peakDB = processor_.inputPeakDB();
    auto meterArea = juce::Rectangle<int>(vfoBar.getRight() - 178, vfoBar.getY() + 9, 122, 16);
    drawAnaLineMeter(g, meterArea, peakDB, Palette::radioAccent);

    g.setFont(monoFont(8.5f, true));
    g.setColour(peakDB > -1.0f ? Palette::alertRed : Palette::muted);
    g.drawText(peakDB <= -99.0f ? "-INF" : juce::String::formatted("%+.1f dB", peakDB),
               vfoBar.getRight() - 52, vfoBar.getY(), 46, vfoBar.getHeight(), juce::Justification::centredRight, false);

    // Subtle divider above bars section
    g.setColour(Palette::border);
    g.drawHorizontalLine(vfoBar.getBottom() + 36, static_cast<float>(frame.getX() + 10), static_cast<float>(frame.getRight() - 10));

    // Footer status strip
    auto footer = juce::Rectangle<int>(frame.getX() + 10, frame.getBottom() - 20, frame.getWidth() - 20, 14);
    g.setFont(monoFont(8.0f, false));
    g.setColour(Palette::muted.withAlpha(0.75f));
    g.drawText("SHM /analine_radio_daw_v2  |  256-SMP RT + BOUNCE  |  DBL-CLICK BAR TO RESET",
               footer, juce::Justification::centredLeft, false);
}

void AnaLineRadioTXEditor::resized() {
    if (!coarseBar_ || !fineBar_ || !powerBar_ || !gainBar_ ||
        !posXBar_ || !posYBar_ || !heightBar_ || !azimBar_) return;
    auto frame = getLocalBounds().reduced(6);
    auto header = frame.removeFromTop(34);
    slotBox_.setBounds(header.getRight() - 86, header.getY() + 6, 78, 22);

    // Transport/control strip right under VFO
    auto row1 = juce::Rectangle<int>(frame.getX() + 10, header.getBottom() + 48, frame.getWidth() - 20, 22);
    powerBtn_.setBounds(row1.removeFromLeft(56));
    row1.removeFromLeft(6);
    modeBox_.setBounds(row1.removeFromLeft(112));
    row1.removeFromLeft(6);
    muteDryBtn_.setBounds(row1.removeFromLeft(90));
    row1.removeFromLeft(12);
    pushBtn_.setBounds(row1.removeFromRight(80));
    row1.removeFromRight(6);
    pullBtn_.setBounds(row1.removeFromRight(84));

    // 2 columns x 4 rows of AnaLine Horizontal Bars
    auto grid = juce::Rectangle<int>(frame.getX() + 10, row1.getBottom() + 14, frame.getWidth() - 20, 148);
    const int colGap = 14;
    const int colW = (grid.getWidth() - colGap) / 2;
    const int rowH = 34;

    auto place = [&](int col, int row, analine::AnaLineBarSlider& bar) {
        const int x = grid.getX() + col * (colW + colGap);
        const int y = grid.getY() + row * rowH;
        bar.setBounds(x, y, colW, 28);
    };

    place(0, 0, *coarseBar_);
    place(1, 0, *fineBar_);
    place(0, 1, *powerBar_);
    place(1, 1, *gainBar_);
    place(0, 2, *posXBar_);
    place(1, 2, *posYBar_);
    place(0, 3, *heightBar_);
    place(1, 3, *azimBar_);
}

void AnaLineRadioTXEditor::timerCallback() {
    repaint();
}
