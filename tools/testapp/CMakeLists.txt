# The test app: a stand-in for Sons Of The Forest. The bridge sits next to it
# as dxgi.dll, as in the game folder, and the loader binds it by name; the
# fake GameAssembly.dll plays the game's il2cpp side and fake_nvngx.dll the
# DLSS calls of NVIDIA's Unity plugin. It does not link sfg_core: like the
# game, it sees only the DLL.
add_executable(testapp main.cpp)
target_link_libraries(testapp PRIVATE d3d11 dxgi)
target_include_directories(testapp PRIVATE "${CMAKE_SOURCE_DIR}/src" "${CMAKE_SOURCE_DIR}/tests")

# An explicit directory, so that the copy step needs no generator expression
# naming testapp (which would make it depend on testapp).
set(SFG_TESTAPP_DIR "${CMAKE_CURRENT_BINARY_DIR}/$<CONFIG>")
set_target_properties(testapp PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${SFG_TESTAPP_DIR}")

set(SFG_TESTAPP_SL_COMMANDS)
if(SFG_SL_DLLS)
    set(SFG_TESTAPP_SL_COMMANDS
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${SFG_TESTAPP_DIR}/sotf-dlssg/sl"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different ${SFG_SL_DLLS} "${SFG_TESTAPP_DIR}/sotf-dlssg/sl")
endif()
add_custom_target(testapp_payload ALL
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${SFG_TESTAPP_DIR}"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "$<TARGET_FILE:sotf-dlssg>" "${SFG_TESTAPP_DIR}/dxgi.dll"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "$<TARGET_FILE:fake_nvngx>" "$<TARGET_FILE:fake_gameassembly>"
            "${SFG_TESTAPP_DIR}"
    ${SFG_TESTAPP_SL_COMMANDS}
    COMMENT "Copying the bridge as dxgi.dll, the fakes and the Streamline DLLs next to testapp.exe"
    VERBATIM)
add_dependencies(testapp_payload sotf-dlssg fake_nvngx fake_gameassembly)
add_dependencies(testapp testapp_payload)
