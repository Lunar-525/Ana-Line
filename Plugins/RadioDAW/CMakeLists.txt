cmake_minimum_required(VERSION 3.22)

project(AnaLineRadioDAW VERSION 0.2.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_STANDARD 11)
set(CMAKE_OSX_DEPLOYMENT_TARGET "13.0" CACHE STRING "Minimum macOS deployment target")

# Locate JUCE: prefer local JUCE_DIR or ThirdParty/JUCE, fallback to FetchContent.
set(ANALINE_THIRD_PARTY_JUCE "${CMAKE_CURRENT_SOURCE_DIR}/../../ThirdParty/JUCE")
if(DEFINED JUCE_DIR AND EXISTS "${JUCE_DIR}/CMakeLists.txt")
    message(STATUS "Using JUCE from JUCE_DIR: ${JUCE_DIR}")
    add_subdirectory("${JUCE_DIR}" "${CMAKE_BINARY_DIR}/JUCE")
elseif(EXISTS "${ANALINE_THIRD_PARTY_JUCE}/CMakeLists.txt")
    message(STATUS "Using JUCE from ThirdParty/JUCE: ${ANALINE_THIRD_PARTY_JUCE}")
    add_subdirectory("${ANALINE_THIRD_PARTY_JUCE}" "${CMAKE_BINARY_DIR}/JUCE")
else()
    include(FetchContent)
    message(STATUS "Fetching JUCE 8.0.4 via FetchContent...")
    FetchContent_Declare(
        JUCE
        GIT_REPOSITORY https://github.com/juce-framework/JUCE.git
        GIT_TAG 8.0.4
        GIT_SHALLOW TRUE
    )
    FetchContent_MakeAvailable(JUCE)
endif()

# Shared C11 ABI bridge library (exact same header & source used by AnaLine Swift host)
set(ANALINE_CRADIODAW_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../Sources/CRadioDAW")
add_library(RadioDAWBridge STATIC
    "${ANALINE_CRADIODAW_DIR}/RadioDAWBridge.c"
)
target_include_directories(RadioDAWBridge PUBLIC
    "${ANALINE_CRADIODAW_DIR}/include"
)
set_target_properties(RadioDAWBridge PROPERTIES POSITION_INDEPENDENT_CODE ON)

option(ANALINE_COPY_PLUGINS "Copy built VST3/AU plugins to ~/Library/Audio/Plug-Ins" ON)

# ---------- 1. AnaLine Radio TX Plugin (VST3 + AU) ----------
juce_add_plugin(AnaLineRadioTX
    COMPANY_NAME "AnaLine"
    BUNDLE_ID "com.analine.radio.tx"
    IS_SYNTH FALSE
    NEEDS_MIDI_INPUT FALSE
    NEEDS_MIDI_OUTPUT FALSE
    IS_MIDI_EFFECT FALSE
    EDITOR_WANTS_KEYBOARD_FOCUS FALSE
    COPY_PLUGIN_AFTER_BUILD ${ANALINE_COPY_PLUGINS}
    PLUGIN_MANUFACTURER_CODE AnLn
    PLUGIN_CODE AlTx
    FORMATS VST3 AU
    PRODUCT_NAME "AnaLine Radio TX"
    VST3_CATEGORIES "Fx" "Network"
)

target_sources(AnaLineRadioTX PRIVATE
    Source/TX/TXPluginProcessor.cpp
    Source/TX/TXPluginEditor.cpp
)

target_include_directories(AnaLineRadioTX PRIVATE
    Source
    Source/Shared
    Source/TX
)

target_compile_definitions(AnaLineRadioTX PUBLIC
    JUCE_WEB_BROWSER=0
    JUCE_USE_CURL=0
    JUCE_VST3_CAN_REPLACE_VST2=0
    JUCE_DISPLAY_SPLASH_SCREEN=0
)

target_link_libraries(AnaLineRadioTX PRIVATE
    RadioDAWBridge
    juce::juce_audio_utils
    juce::juce_dsp
    PUBLIC
    juce::juce_recommended_config_flags
    juce::juce_recommended_lto_flags
    juce::juce_recommended_warning_flags
)

# ---------- 2. AnaLine Radio RX Plugin (Software Instrument: VST3 + AU) ----------
juce_add_plugin(AnaLineRadioRX
    COMPANY_NAME "AnaLine"
    BUNDLE_ID "com.analine.radio.rx"
    IS_SYNTH TRUE
    NEEDS_MIDI_INPUT TRUE
    NEEDS_MIDI_OUTPUT FALSE
    IS_MIDI_EFFECT FALSE
    EDITOR_WANTS_KEYBOARD_FOCUS FALSE
    COPY_PLUGIN_AFTER_BUILD ${ANALINE_COPY_PLUGINS}
    PLUGIN_MANUFACTURER_CODE AnLn
    PLUGIN_CODE AlRx
    AU_MAIN_TYPE kAudioUnitType_MusicDevice
    FORMATS VST3 AU
    PRODUCT_NAME "AnaLine Radio RX"
    VST3_CATEGORIES "Instrument" "Synth"
)

target_sources(AnaLineRadioRX PRIVATE
    Source/RX/RXPluginProcessor.cpp
    Source/RX/RXPluginEditor.cpp
)

target_include_directories(AnaLineRadioRX PRIVATE
    Source
    Source/Shared
    Source/RX
)

target_compile_definitions(AnaLineRadioRX PUBLIC
    JUCE_WEB_BROWSER=0
    JUCE_USE_CURL=0
    JUCE_VST3_CAN_REPLACE_VST2=0
    JUCE_DISPLAY_SPLASH_SCREEN=0
)

target_link_libraries(AnaLineRadioRX PRIVATE
    RadioDAWBridge
    juce::juce_audio_utils
    juce::juce_dsp
    PUBLIC
    juce::juce_recommended_config_flags
    juce::juce_recommended_lto_flags
    juce::juce_recommended_warning_flags
)
