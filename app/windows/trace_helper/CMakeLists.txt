# docuveil_trace.exe: the admin helper behind "Folder activity" (see main.cpp).
cmake_minimum_required(VERSION 3.14)
project(docuveil_trace LANGUAGES CXX)

# WIN32: a windowless program, so no console window appears.
add_executable(docuveil_trace WIN32 "main.cpp")
target_link_options(docuveil_trace PRIVATE /ENTRY:wmainCRTStartup)
target_compile_features(docuveil_trace PRIVATE cxx_std_17)
target_compile_definitions(docuveil_trace PRIVATE UNICODE _UNICODE NOMINMAX)
target_compile_options(docuveil_trace PRIVATE /W3 /EHsc)
target_link_libraries(docuveil_trace PRIVATE tdh advapi32)
