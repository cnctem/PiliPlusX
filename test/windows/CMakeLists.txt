cmake_minimum_required(VERSION 3.14)
project(app_identity_tests LANGUAGES CXX)

if(NOT WIN32)
  message(FATAL_ERROR "Application identity tests require Windows")
endif()

enable_testing()
add_executable(app_identity_test
  "app_identity_test.cpp"
  "../../windows/runner/app_identity.cpp"
)
target_include_directories(app_identity_test PRIVATE "../../windows/runner")
target_compile_features(app_identity_test PRIVATE cxx_std_17)
target_compile_definitions(app_identity_test PRIVATE UNICODE _UNICODE NOMINMAX)
target_link_libraries(app_identity_test PRIVATE
  shell32 shlwapi advapi32 ole32 propsys uuid)
if(MSVC)
  target_compile_options(app_identity_test PRIVATE /W4 /WX /EHsc /utf-8)
endif()

# Run the same executable from another location, including non-ASCII characters
# and spaces, with a working directory that is different from its own directory.
set(RELOCATED_TEST_DIR
  "$<TARGET_FILE_DIR:app_identity_test>/SMTC identity 测试")
add_custom_command(TARGET app_identity_test POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E make_directory
    "$<TARGET_FILE_DIR:app_identity_test>/data" "${RELOCATED_TEST_DIR}/data"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/runner/resources/app_icon.ico"
    "$<TARGET_FILE_DIR:app_identity_test>/data/app_icon.ico"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/runner/resources/app_icon.ico"
    "${RELOCATED_TEST_DIR}/data/app_icon.ico"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "$<TARGET_FILE:app_identity_test>" "${RELOCATED_TEST_DIR}/PiliPlusX.exe"
  VERBATIM
)

add_test(NAME app_identity COMMAND app_identity_test)
add_test(NAME app_identity_relocated
  COMMAND "${RELOCATED_TEST_DIR}/PiliPlusX.exe")
