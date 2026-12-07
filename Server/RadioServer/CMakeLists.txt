cmake_minimum_required(VERSION 3.20)
project(AnaLineRadioServer LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(AnaLineRadioServer
    src/main.cpp
    src/server.cpp
)

target_include_directories(AnaLineRadioServer PRIVATE src)

if(WIN32)
    target_compile_definitions(AnaLineRadioServer PRIVATE WIN32_LEAN_AND_MEAN NOMINMAX _CRT_SECURE_NO_WARNINGS)
    target_link_libraries(AnaLineRadioServer PRIVATE ws2_32)
    if(MSVC)
        target_compile_options(AnaLineRadioServer PRIVATE /W4 /utf-8)
    endif()
else()
    target_compile_options(AnaLineRadioServer PRIVATE -Wall -Wextra -Wpedantic)
    find_package(Threads REQUIRED)
    target_link_libraries(AnaLineRadioServer PRIVATE Threads::Threads)
endif()
