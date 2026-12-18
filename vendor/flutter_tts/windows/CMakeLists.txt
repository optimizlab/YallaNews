cmake_minimum_required(VERSION 3.10)

add_library(flutter_tts_plugin STATIC
    flutter_tts/flutter_tts_plugin.cpp
    flutter_tts/flutter_tts_plugin.h
)

target_include_directories(flutter_tts_plugin PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}
)

target_link_libraries(flutter_tts_plugin PUBLIC flutter flutter_wrapper_plugin)
