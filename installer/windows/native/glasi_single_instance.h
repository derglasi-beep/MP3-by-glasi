#pragma once
#include <windows.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>
#include <cwchar>
#include <cstdint>
#include <cstdlib>

// The guard runs before the Flutter window/engine is created.
// Keep the handle alive until process exit; Windows releases it on crashes.
namespace glasi {
inline HANDLE instance_mutex = nullptr;
enum class LaunchResult { primary, forwarded, failed };

inline std::wstring InstanceKey() {
  std::wstring path(32768, L'\0');
  DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  path.resize(length);
  if (!path.empty()) CharLowerBuffW(path.data(), static_cast<DWORD>(path.size()));
  uint64_t hash = 14695981039346656037ull;
  for (wchar_t c : path) {
    hash ^= static_cast<uint64_t>(c);
    hash *= 1099511628211ull;
  }
  return std::to_wstring(hash);
}

inline LaunchResult AcquireOrForward(const std::vector<std::string>& arguments) {
  wchar_t local[32768] = {};
  DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", local, 32768);
  if (length == 0 || length >= 32768) return LaunchResult::primary;
  const auto key = InstanceKey();
  const auto directory = std::filesystem::path(local) / L"GlasiSoftware" /
      L"MP3byGlasi" / L"instance-v2" / key;
  std::error_code error;
  std::filesystem::create_directories(directory, error);
  if (error) return LaunchResult::primary;  // Dart fallback when unavailable.
  const auto name = L"Local\\GlasiSoftware.MP3byGlasi." + key;
  HANDLE mutex = CreateMutexW(nullptr, FALSE, name.c_str());
  if (mutex == nullptr) return LaunchResult::primary;
  if (GetLastError() != ERROR_ALREADY_EXISTS) {
    if (!SetEnvironmentVariableW(L"GLASI_NATIVE_HANDOFF_DIR", directory.c_str())) {
      CloseHandle(mutex);
      return LaunchResult::primary;
    }
    instance_mutex = mutex;
    return LaunchResult::primary;
  }
  CloseHandle(mutex);
  // A normal second launch does not create another player.
  if (arguments.empty()) return LaunchResult::forwarded;

  // Publish a complete UTF-8 argument list atomically so the primary never
  // reads a partial request. Win32 filenames cannot contain newlines.
  FILETIME time;
  GetSystemTimeAsFileTime(&time);
  ULARGE_INTEGER stamp;
  stamp.LowPart = time.dwLowDateTime;
  stamp.HighPart = time.dwHighDateTime;
  const auto prefix = std::to_wstring(stamp.QuadPart) + L"-" +
      std::to_wstring(GetCurrentProcessId());
  const auto temporary = directory / (prefix + L".tmp");
  const auto ready = directory / (prefix + L".ready");
  {
    std::ofstream out(temporary, std::ios::binary | std::ios::trunc);
    if (!out) return LaunchResult::failed;
    for (const auto& argument : arguments) out << argument << '\n';
    out.close();
    if (!out) {
      std::filesystem::remove(temporary, error);
      return LaunchResult::failed;
    }
  }
  if (!MoveFileExW(temporary.c_str(), ready.c_str(), MOVEFILE_WRITE_THROUGH)) {
    std::filesystem::remove(temporary, error);
    return LaunchResult::failed;
  }
  return LaunchResult::forwarded;
}
}  // namespace glasi
