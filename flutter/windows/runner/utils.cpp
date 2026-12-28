#include "utils.h"
#include <windows.h>
#include <vector>
#include <string>

std::vector<std::string> GetCommandLineArguments() {
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  std::vector<std::string> args;
  if (argv) {
    for (int i = 0; i < argc; i++) {
      int len = ::WideCharToMultiByte(CP_UTF8,0,argv[i],-1,nullptr,0,nullptr,nullptr);
      std::string arg(len ? len - 1 : 0, '\0');
      ::WideCharToMultiByte(CP_UTF8,0,argv[i],-1,arg.data(),len,nullptr,nullptr);
      args.push_back(arg);
    }
    ::LocalFree(argv);
  }
  return args;
}

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE* unused;
    freopen_s(&unused, "CONOUT$", "w", stdout);
    freopen_s(&unused, "CONOUT$", "w", stderr);
  }
}
