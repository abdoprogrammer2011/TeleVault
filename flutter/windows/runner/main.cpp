#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <exception>

#include "flutter_window.h"
#include "utils.h"
#include <fstream>
#include <filesystem>

namespace {
void WriteStartupLog(const char* message) {
  try {
    wchar_t tempPath[MAX_PATH]{};
    if (::GetTempPathW(MAX_PATH, tempPath) == 0) return;
    std::filesystem::path logPath(tempPath);
    logPath /= "televault-startup.log";
    std::ofstream log(logPath, std::ios::app);
    if (log) log << message << '\n';
  } catch (...) {
  }
}

class ScopedComInitializer {
 public:
  ScopedComInitializer()
      : result_(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)) {}

  ~ScopedComInitializer() {
    if (SUCCEEDED(result_)) ::CoUninitialize();
  }

  HRESULT result() const { return result_; }

 private:
  HRESULT result_;
};
}

int APIENTRY wWinMain(_In_ HINSTANCE, _In_ HINSTANCE, _In_ PWSTR, _In_ int) {
  try {
  WriteStartupLog("native_start");
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  ScopedComInitializer com_initializer;
  if (FAILED(com_initializer.result())) {
    WriteStartupLog("com_initialization_failed");
    return EXIT_FAILURE;
  }
  WriteStartupLog("com_initialized");
  flutter::DartProject project(L"data");
  WriteStartupLog("dart_project_created");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));
  FlutterWindow window(project);
  WriteStartupLog("flutter_window_created");
  Win32Window::Point origin{10, 10};
  Win32Window::Size size{1280, 720};
  if (!window.Create(L"TeleVault", origin, size)) return EXIT_FAILURE;
  WriteStartupLog("window_created");
  window.SetQuitOnClose(true);
  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  return EXIT_SUCCESS;
  } catch (const std::exception& error) {
    WriteStartupLog(error.what());
    OutputDebugStringA(error.what());
    return EXIT_FAILURE;
  } catch (...) {
    WriteStartupLog("unknown_native_startup_failure");
    OutputDebugStringA("TeleVault: unknown native startup failure");
    return EXIT_FAILURE;
  }
}
