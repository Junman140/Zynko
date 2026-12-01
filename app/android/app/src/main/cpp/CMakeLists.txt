cmake_minimum_required(VERSION 3.22.1)
project(zynko_ndi LANGUAGES CXX)

add_library(zynko_ndi SHARED ndi_jni.cpp)
target_compile_features(zynko_ndi PRIVATE cxx_std_17)
target_compile_options(zynko_ndi PRIVATE -Wall -Wextra -Werror -O3)

set(NDI_ANDROID_LIBRARY "${NDI_ANDROID_ROOT}/lib/${ANDROID_ABI}/libndi.so")
if (NDI_ANDROID_ROOT
    AND EXISTS "${NDI_ANDROID_ROOT}/include/Processing.NDI.Lib.h"
    AND EXISTS "${NDI_ANDROID_LIBRARY}")
    add_library(ndi SHARED IMPORTED)
    set_target_properties(ndi PROPERTIES IMPORTED_LOCATION "${NDI_ANDROID_LIBRARY}")
    target_include_directories(zynko_ndi PRIVATE "${NDI_ANDROID_ROOT}/include")
    target_compile_definitions(zynko_ndi PRIVATE ZYNKO_NDI_SDK_AVAILABLE=1)
    target_link_libraries(zynko_ndi PRIVATE ndi)
else()
    target_compile_definitions(zynko_ndi PRIVATE ZYNKO_NDI_SDK_AVAILABLE=0)
endif()

find_library(android-log log)
target_link_libraries(zynko_ndi PRIVATE ${android-log})
