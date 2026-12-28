#include "win32_window.h"
#include <shellscalingapi.h>

bool Win32Window::Create(const std::wstring& title, const Point& origin, const Size& size) {
  WNDCLASSW window_class{};
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  window_class.lpszClassName = L"TELEVAULT_FLUTTER_WINDOW";
  window_class.style = CS_HREDRAW | CS_VREDRAW;
  window_class.lpfnWndProc = WndProc;
  RegisterClassW(&window_class);
  window_handle_ = CreateWindowW(window_class.lpszClassName, title.c_str(), WS_OVERLAPPEDWINDOW,
      origin.x, origin.y, size.width, size.height, nullptr, nullptr,
      GetModuleHandle(nullptr), this);
  if (!window_handle_) return false;
  GetClientRect(window_handle_, &frame);
  ShowWindow(window_handle_, SW_SHOWNORMAL);
  UpdateWindow(window_handle_);
  return OnCreate();
}

LRESULT CALLBACK Win32Window::WndProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    auto cs = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
  }
  auto* window = reinterpret_cast<Win32Window*>(GetWindowLongPtr(hwnd, GWLP_USERDATA));
  if (window) {
    if (message == WM_DESTROY) { window->OnDestroy(); PostQuitMessage(0); return 0; }
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}

void Win32Window::SetQuitOnClose(bool) {}
void Win32Window::Destroy() { if (window_handle_) DestroyWindow(window_handle_); }
void Win32Window::SetChildContent(HWND content) { SetParent(content, window_handle_); }
bool Win32Window::OnCreate() { return true; }
void Win32Window::OnDestroy() {}
