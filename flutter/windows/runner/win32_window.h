#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_
#include <windows.h>
#include <string>

class Win32Window {
 public:
  struct Point {
    int x;
    int y;
  };
  struct Size {
    int width;
    int height;
  };
  bool Create(const std::wstring& title, const Point& origin, const Size& size);
  void SetQuitOnClose(bool value);
  void Destroy();
 protected:
  virtual bool OnCreate();
  virtual void OnDestroy();
  RECT frame;
  void SetChildContent(HWND content);
 private:
  HWND window_handle_ = nullptr;
  static LRESULT CALLBACK WndProc(HWND, UINT, WPARAM, LPARAM);
};
#endif
