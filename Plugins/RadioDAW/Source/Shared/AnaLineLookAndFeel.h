#pragma once

#include <juce_gui_extra/juce_gui_extra.h>
#include <juce_audio_processors/juce_audio_processors.h>
#include <cmath>
#include <functional>

namespace analine {

/// Exact color palette from AnaLine's TVPropagationPalette & EditingTool.radio.logoAccentColor.
namespace Palette {
    inline const juce::Colour background { 0xff000000 }; // Pure black window backing
    inline const juce::Colour panel      { 0xff0b0e0f }; // rgb(0.045, 0.055, 0.06)
    inline const juce::Colour well       { 0xff040607 }; // Recessed dark instrument well
    inline const juce::Colour ink        { 0xffdee6e6 }; // rgb(0.87, 0.90, 0.90)
    inline const juce::Colour muted      { 0xff879699 }; // rgb(0.53, 0.59, 0.60)
    inline const juce::Colour radioAccent{ 0xffb8a1f2 }; // rgb(184/255, 161/255, 242/255)
    inline const juce::Colour goldAccent { 0xffe6cc75 }; // rgb(0.90, 0.80, 0.46)
    inline const juce::Colour linkGreen  { 0xff34d399 }; // Active DAW link
    inline const juce::Colour warnAmber  { 0xfff59e0b }; // Idle / waiting
    inline const juce::Colour alertRed   { 0xffe05252 }; // Overload / offline
    inline const juce::Colour border     = ink.withAlpha(0.10f);
    inline const juce::Colour borderHi   = juce::Colours::white.withAlpha(0.16f);
}

inline juce::Font monoFont(float size, bool bold = false) {
    return juce::Font(juce::FontOptions(juce::Font::getDefaultMonospacedFontName(),
                                        size,
                                        bold ? juce::Font::bold : juce::Font::plain));
}

inline juce::Font uiFont(float size, bool bold = false) {
    return juce::Font(juce::FontOptions(size, bold ? juce::Font::bold : juce::Font::plain));
}

/// Sharp 0px-radius dark instrument LookAndFeel matching AnaLine's native Radio workspace.
class AnaLineLookAndFeel : public juce::LookAndFeel_V4 {
public:
    AnaLineLookAndFeel() {
        setColour(juce::ResizableWindow::backgroundColourId, Palette::background);
        setColour(juce::ComboBox::backgroundColourId, Palette::well);
        setColour(juce::ComboBox::textColourId, Palette::ink);
        setColour(juce::ComboBox::outlineColourId, Palette::borderHi);
        setColour(juce::ComboBox::arrowColourId, Palette::muted);
        setColour(juce::PopupMenu::backgroundColourId, Palette::panel);
        setColour(juce::PopupMenu::textColourId, Palette::ink);
        setColour(juce::PopupMenu::highlightedBackgroundColourId, Palette::radioAccent.withAlpha(0.28f));
        setColour(juce::PopupMenu::highlightedTextColourId, Palette::ink);
        setColour(juce::TextButton::buttonColourId, Palette::panel);
        setColour(juce::TextButton::buttonOnColourId, Palette::radioAccent.withAlpha(0.25f));
        setColour(juce::TextButton::textColourOffId, Palette::ink);
        setColour(juce::TextButton::textColourOnId, Palette::radioAccent);
    }

    void drawComboBox(juce::Graphics& g, int width, int height, bool isButtonDown,
                      int, int, int, int, juce::ComboBox& box) override {
        auto bounds = juce::Rectangle<float>(0, 0, static_cast<float>(width), static_cast<float>(height));
        g.setColour(isButtonDown ? Palette::radioAccent.withAlpha(0.14f) : Palette::well);
        g.fillRect(bounds);
        g.setColour(box.isMouseOver() ? Palette::radioAccent.withAlpha(0.65f) : Palette::borderHi);
        g.drawRect(bounds, 0.75f);

        // Minimalist sharp chevron on right
        juce::Path p;
        const float cx = static_cast<float>(width) - 10.0f;
        const float cy = static_cast<float>(height) * 0.5f;
        p.startNewSubPath(cx - 3.0f, cy - 1.5f);
        p.lineTo(cx, cy + 2.0f);
        p.lineTo(cx + 3.0f, cy - 1.5f);
        g.setColour(Palette::muted);
        g.strokePath(p, juce::PathStrokeType(1.25f));
    }

    juce::Font getComboBoxFont(juce::ComboBox&) override {
        return monoFont(10.5f, true);
    }

    void positionComboBoxText(juce::ComboBox& box, juce::Label& label) override {
        label.setBounds(6, 1, box.getWidth() - 20, box.getHeight() - 2);
        label.setFont(getComboBoxFont(box));
        label.setColour(juce::Label::textColourId, Palette::ink);
    }

    void drawButtonBackground(juce::Graphics& g, juce::Button& button, const juce::Colour&,
                              bool isHighlighted, bool isDown) override {
        auto bounds = button.getLocalBounds().toFloat();
        const bool on = button.getToggleState();
        if (on) {
            g.setColour(Palette::radioAccent.withAlpha(isDown ? 0.35f : 0.22f));
        } else {
            g.setColour(isDown ? juce::Colours::white.withAlpha(0.12f)
                               : (isHighlighted ? juce::Colours::white.withAlpha(0.08f) : Palette::well));
        }
        g.fillRect(bounds);
        g.setColour(on ? Palette::radioAccent.withAlpha(0.85f)
                       : (isHighlighted ? Palette::radioAccent.withAlpha(0.55f) : Palette::borderHi));
        g.drawRect(bounds, on ? 1.0f : 0.75f);
    }

    void drawButtonText(juce::Graphics& g, juce::TextButton& button, bool, bool) override {
        g.setFont(monoFont(9.5f, true));
        const bool on = button.getToggleState();
        g.setColour(on ? Palette::radioAccent : Palette::ink);
        g.drawFittedText(button.getButtonText(), button.getLocalBounds().reduced(4, 0),
                         juce::Justification::centred, 1);
    }

    void drawToggleButton(juce::Graphics& g, juce::ToggleButton& button,
                          bool isHighlighted, bool isDown) override {
        auto bounds = button.getLocalBounds().toFloat();
        const bool on = button.getToggleState();
        const juce::Colour accent = button.findColour(juce::ToggleButton::tickColourId);
        const juce::Colour activeCol = accent.isTransparent() ? Palette::radioAccent : accent;

        g.setColour(on ? activeCol.withAlpha(isDown ? 0.34f : 0.22f)
                       : (isHighlighted ? juce::Colours::white.withAlpha(0.08f) : Palette::well));
        g.fillRect(bounds);
        g.setColour(on ? activeCol.withAlpha(0.85f) : Palette::borderHi);
        g.drawRect(bounds, on ? 1.0f : 0.75f);

        // Status dot + uppercase monospace label
        const float dotSize = 5.0f;
        const float dotX = 7.0f;
        const float dotY = (bounds.getHeight() - dotSize) * 0.5f;
        g.setColour(on ? activeCol : Palette::muted.withAlpha(0.45f));
        g.fillRect(dotX, dotY, dotSize, dotSize);

        g.setFont(monoFont(9.5f, true));
        g.setColour(on ? activeCol : Palette::muted);
        g.drawFittedText(button.getButtonText(),
                         button.getLocalBounds().withTrimmedLeft(16).withTrimmedRight(4),
                         juce::Justification::centredLeft, 1);
    }

    void drawPopupMenuBackground(juce::Graphics& g, int width, int height) override {
        g.fillAll(Palette::panel);
        g.setColour(Palette::borderHi);
        g.drawRect(0, 0, width, height, 1);
    }

    juce::Font getPopupMenuFont() override {
        return monoFont(10.5f, false);
    }
};

/// 1:1 recreation of AnaLine's `RadioHorizontalBar` (sharp recessed track,
/// accent fill bar with optional center-zero split, crisp 2.5px white cursor,
/// monospace title + value header, drag & double-click reset).
class AnaLineBarSlider : public juce::Component, private juce::AudioProcessorParameter::Listener {
public:
    AnaLineBarSlider(juce::AudioProcessorValueTreeState& apvts,
                     const juce::String& paramID,
                     const juce::String& title,
                     std::function<juce::String(float)> formatter,
                     bool centerZero = false,
                     juce::Colour accent = Palette::radioAccent)
        : title_(title),
          formatter_(std::move(formatter)),
          centerZero_(centerZero),
          accent_(accent) {
        param_ = apvts.getParameter(paramID);
        raw_ = apvts.getRawParameterValue(paramID);
        if (param_) {
            defaultNorm_ = param_->getDefaultValue();
            param_->addListener(this);
        }
    }

    ~AnaLineBarSlider() override {
        if (param_) param_->removeListener(this);
    }

    void paint(juce::Graphics& g) override {
        auto bounds = getLocalBounds();
        auto header = bounds.removeFromTop(14);
        const float val = raw_ ? raw_->load(std::memory_order_relaxed) : 0.0f;
        const float norm = param_ ? juce::jlimit(0.0f, 1.0f, param_->getValue()) : 0.0f;

        g.setFont(monoFont(8.5f, true));
        g.setColour(Palette::muted);
        g.drawText(title_, header, juce::Justification::centredLeft, false);

        g.setFont(monoFont(9.0f, true));
        g.setColour(Palette::ink);
        g.drawText(formatter_ ? formatter_(val) : juce::String(val, 2),
                   header, juce::Justification::centredRight, false);

        bounds.removeFromTop(2);
        auto track = bounds.removeFromTop(11).toFloat();
        if (track.getWidth() <= 2.0f) return;

        // Recessed track fill
        g.setColour(juce::Colours::black.withAlpha(0.75f));
        g.fillRect(track);

        const float w = track.getWidth();
        const float h = track.getHeight();
        float zeroNorm = 0.0f;
        if (centerZero_ && param_) {
            zeroNorm = juce::jlimit(0.0f, 1.0f, param_->convertTo0to1(0.0f));
        }

        const float fillLeft = centerZero_ ? std::min(norm, zeroNorm) * w : 0.0f;
        const float fillW = centerZero_ ? std::max(2.0f, std::abs(norm - zeroNorm) * w)
                                        : std::max(2.0f, norm * w);
        g.setColour(accent_.withAlpha(hovered_ ? 0.85f : 0.72f));
        g.fillRect(track.getX() + fillLeft, track.getY() + 1.0f, fillW, h - 2.0f);

        if (centerZero_) {
            g.setColour(juce::Colours::white.withAlpha(0.55f));
            g.fillRect(track.getX() + zeroNorm * w, track.getY(), 1.0f, h);
        }

        // Sharp 2.5px white cursor
        const float cursorX = juce::jlimit(0.0f, w - 2.5f, norm * w - 1.25f);
        g.setColour(juce::Colours::white);
        g.fillRect(track.getX() + cursorX, track.getY(), 2.5f, h);

        // 0.75px border
        g.setColour(hovered_ ? accent_.withAlpha(0.65f) : Palette::borderHi);
        g.drawRect(track, 0.75f);
    }

    void mouseEnter(const juce::MouseEvent&) override { hovered_ = true; repaint(); }
    void mouseExit(const juce::MouseEvent&) override { hovered_ = false; repaint(); }

    void mouseDown(const juce::MouseEvent& e) override {
        if (!param_) return;
        if (e.mods.isPopupMenu()) return;
        dragging_ = true;
        param_->beginChangeGesture();
        updateFromX(e.position.x);
    }

    void mouseDrag(const juce::MouseEvent& e) override {
        if (!dragging_ || !param_) return;
        updateFromX(e.position.x);
    }

    void mouseUp(const juce::MouseEvent&) override {
        if (!dragging_ || !param_) return;
        dragging_ = false;
        param_->endChangeGesture();
    }

    void mouseDoubleClick(const juce::MouseEvent&) override {
        if (!param_) return;
        param_->beginChangeGesture();
        param_->setValueNotifyingHost(defaultNorm_);
        param_->endChangeGesture();
        repaint();
    }

private:
    void updateFromX(float x) {
        const float w = std::max(1.0f, static_cast<float>(getWidth()));
        const float norm = juce::jlimit(0.0f, 1.0f, x / w);
        param_->setValueNotifyingHost(norm);
        repaint();
    }

    void parameterValueChanged(int, float) override {
        juce::MessageManager::callAsync([safe = juce::Component::SafePointer<AnaLineBarSlider>(this)] {
            if (safe) safe->repaint();
        });
    }
    void parameterGestureChanged(int, bool) override {}

    juce::RangedAudioParameter* param_ = nullptr;
    std::atomic<float>* raw_ = nullptr;
    juce::String title_;
    std::function<juce::String(float)> formatter_;
    bool centerZero_ = false;
    juce::Colour accent_;
    float defaultNorm_ = 0.0f;
    bool hovered_ = false;
    bool dragging_ = false;
};

/// Draws the AnaLine wordmark + radio slash accent + module subtitle.
inline void drawAnaLineHeaderBrand(juce::Graphics& g, juce::Rectangle<int> area, const juce::String& moduleTag) {
    g.setFont(monoFont(12.5f, true));
    g.setColour(Palette::ink);
    g.drawText("ANA", area.getX(), area.getY(), 34, area.getHeight(), juce::Justification::centredLeft, false);

    // Signature diagonal slash in Radio lavender accent
    const float sx = static_cast<float>(area.getX() + 33);
    const float sy = static_cast<float>(area.getY() + 7);
    const float sh = static_cast<float>(area.getHeight() - 14);
    juce::Path slash;
    slash.startNewSubPath(sx + 5.0f, sy);
    slash.lineTo(sx, sy + sh);
    g.setColour(Palette::radioAccent);
    g.strokePath(slash, juce::PathStrokeType(2.0f));

    g.setColour(Palette::ink);
    g.drawText("LINE", area.getX() + 41, area.getY(), 40, area.getHeight(), juce::Justification::centredLeft, false);

    // Module pill
    auto pill = juce::Rectangle<int>(area.getX() + 84, area.getY() + 8, 72, area.getHeight() - 16);
    g.setColour(Palette::radioAccent.withAlpha(0.18f));
    g.fillRect(pill);
    g.setColour(Palette::radioAccent.withAlpha(0.75f));
    g.drawRect(pill.toFloat(), 0.75f);
    g.setFont(monoFont(8.5f, true));
    g.setColour(Palette::radioAccent);
    g.drawText(moduleTag, pill, juce::Justification::centred, false);
}

/// Draws a recessed AnaLine-style segmented peak level meter.
inline void drawAnaLineMeter(juce::Graphics& g, juce::Rectangle<int> area, float peakDB, juce::Colour accent) {
    g.setColour(Palette::well);
    g.fillRect(area);
    g.setColour(Palette::borderHi);
    g.drawRect(area.toFloat(), 0.75f);

    const float norm = juce::jlimit(0.0f, 1.0f, (peakDB + 60.0f) / 60.0f);
    auto inner = area.reduced(3, 3);
    constexpr int segments = 18;
    const float segGap = 1.5f;
    const float segW = (static_cast<float>(inner.getWidth()) - segGap * (segments - 1)) / static_cast<float>(segments);
    const int lit = static_cast<int>(std::round(norm * static_cast<float>(segments)));

    for (int i = 0; i < segments; ++i) {
        const float x = static_cast<float>(inner.getX()) + static_cast<float>(i) * (segW + segGap);
        juce::Rectangle<float> seg(x, static_cast<float>(inner.getY()), segW, static_cast<float>(inner.getHeight()));
        if (i < lit) {
            if (i >= segments - 2) g.setColour(Palette::alertRed);
            else if (i >= segments - 5) g.setColour(Palette::goldAccent);
            else g.setColour(accent);
        } else {
            g.setColour(juce::Colours::white.withAlpha(0.06f));
        }
        g.fillRect(seg);
    }
}

} // namespace analine
