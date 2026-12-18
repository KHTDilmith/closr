cmake_minimum_required(VERSION 3.16)
project(ClosrContextMenu LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")

add_library(ClosrContextMenu SHARED
  ClosrContextMenu.cpp
  ClosrContextMenu.def
)

target_compile_definitions(ClosrContextMenu PRIVATE
  UNICODE
  _UNICODE
  WIN32_LEAN_AND_MEAN
  NOMINMAX
)

target_link_libraries(ClosrContextMenu PRIVATE
  ole32
  shell32
  shlwapi
  advapi32
  user32
)
