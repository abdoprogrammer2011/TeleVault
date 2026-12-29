#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <exception>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE, _In_ HINSTANCE, _In_ PWSTR, _In_ int) {
  try {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  flutter::DartProject project(L"data");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));
  FlutterWindow window(project);
  Win32Window::Point origin{10, 10};
  Win32Window::Size size{1280, 720};
  if (!window.Create(L"TeleVault", origin, size)) return EXIT_FAILURE;
  window.SetQuitOnClose(true);
  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  return EXIT_SUCCESS;
  } catch (const std::exception& error) {
    OutputDebugStringA(error.what());
    return EXIT_FAILURE;
  } catch (...) {
    OutputDebugStringA("TeleVault: unknown native startup failure");
    return EXIT_FAILURE;
  }
}
