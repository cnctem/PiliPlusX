#include "app_identity.h"

#include <propkey.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <string>

namespace {

using Microsoft::WRL::ComPtr;

void Check(bool condition, const char* message) {
  if (!condition) throw std::runtime_error(message);
}

// Redirect HKCU only in this process, so tests never modify the user's real
// application registration. Shortcuts also go into a temporary directory.
class TestEnvironment {
 public:
  TestEnvironment() {
    const std::wstring suffix = std::to_wstring(GetCurrentProcessId());
    registry_path_ = L"Software\\PiliPlusX.IdentityTest." + suffix;
    Check(RegCreateKeyExW(HKEY_CURRENT_USER, registry_path_.c_str(), 0, nullptr,
                          0, KEY_ALL_ACCESS, nullptr, &registry_,
                          nullptr) == ERROR_SUCCESS,
          "Could not create the isolated registry");
    if (RegOverridePredefKey(HKEY_CURRENT_USER, registry_) != ERROR_SUCCESS) {
      RegCloseKey(registry_);
      RegDeleteTreeW(HKEY_CURRENT_USER, registry_path_.c_str());
      throw std::runtime_error("Could not redirect HKCU");
    }
    programs_directory = std::filesystem::temp_directory_path() /
                         (L"PiliPlusX identity " + suffix);
    std::filesystem::create_directories(programs_directory);
  }

  ~TestEnvironment() {
    RegOverridePredefKey(HKEY_CURRENT_USER, nullptr);
    RegCloseKey(registry_);
    RegDeleteTreeW(HKEY_CURRENT_USER, registry_path_.c_str());
    std::error_code error;
    std::filesystem::remove_all(programs_directory, error);
  }

  std::filesystem::path programs_directory;

 private:
  HKEY registry_ = nullptr;
  std::wstring registry_path_;
};

std::wstring RegistryString(const std::wstring& key, const wchar_t* name) {
  DWORD size = 0;
  Check(RegGetValueW(HKEY_CURRENT_USER, key.c_str(), name, RRF_RT_REG_SZ,
                     nullptr, nullptr, &size) == ERROR_SUCCESS,
        "Missing application metadata");
  std::wstring value(size / sizeof(wchar_t), L'\0');
  Check(RegGetValueW(HKEY_CURRENT_USER, key.c_str(), name, RRF_RT_REG_SZ,
                     nullptr, value.data(), &size) == ERROR_SUCCESS,
        "Could not read application metadata");
  value.resize(wcslen(value.c_str()));
  return value;
}

void VerifyShortcut(const std::filesystem::path& shortcut_path,
                    const std::wstring& executable_path,
                    const std::wstring& icon_path) {
  ComPtr<IShellLinkW> shortcut;
  Check(
      SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                 IID_PPV_ARGS(&shortcut))),
      "Could not create Shell link reader");
  ComPtr<IPersistFile> file;
  Check(SUCCEEDED(shortcut.As(&file)) &&
            SUCCEEDED(file->Load(shortcut_path.c_str(), STGM_READ)),
        "Missing or invalid Start menu shortcut");
  wchar_t path[32768];
  Check(SUCCEEDED(
            shortcut->GetPath(path, ARRAYSIZE(path), nullptr, SLGP_RAWPATH)) &&
            path == executable_path,
        "Shortcut targets the wrong executable");
  int icon_index = -1;
  Check(SUCCEEDED(
            shortcut->GetIconLocation(path, ARRAYSIZE(path), &icon_index)) &&
            path == icon_path && icon_index == 0,
        "Shortcut points to the wrong icon");
  ComPtr<IPropertyStore> properties;
  Check(SUCCEEDED(shortcut.As(&properties)), "Missing Shell property store");
  PROPVARIANT app_id;
  PropVariantInit(&app_id);
  const HRESULT result = properties->GetValue(PKEY_AppUserModel_ID, &app_id);
  const bool matches = SUCCEEDED(result) && app_id.vt == VT_LPWSTR &&
                       app_id.pwszVal != nullptr &&
                       wcscmp(app_id.pwszVal, kAppUserModelId) == 0;
  PropVariantClear(&app_id);
  Check(matches, "Shortcut and process AppUserModelIDs differ");
}

void RunTests() {
  TestEnvironment environment;
  const auto& programs = environment.programs_directory;
  Check(SUCCEEDED(InitializeAppIdentity(programs.c_str())),
        "Application identity initialization failed");

  PWSTR process_id = nullptr;
  const HRESULT result = GetCurrentProcessExplicitAppUserModelID(&process_id);
  const bool matches = SUCCEEDED(result) && process_id != nullptr &&
                       wcscmp(process_id, kAppUserModelId) == 0;
  CoTaskMemFree(process_id);
  Check(matches, "Process has the wrong AppUserModelID");

  std::wstring executable_path(32768, L'\0');
  const DWORD length =
      GetModuleFileNameW(nullptr, executable_path.data(),
                         static_cast<DWORD>(executable_path.size()));
  Check(length > 0 && length < executable_path.size(),
        "Invalid executable path");
  executable_path.resize(length);
  const std::wstring icon_path =
      (std::filesystem::path(executable_path).parent_path() / L"data" /
       L"app_icon.ico")
          .wstring();
  const std::wstring registry_path =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAppUserModelId;
  Check(RegistryString(registry_path, L"DisplayName") == L"PiliPlusX",
        "Incorrect application display name");
  Check(RegistryString(registry_path, L"IconUri") == icon_path,
        "Icon does not resolve from the current executable directory");
  const auto icon =
      static_cast<HICON>(LoadImageW(nullptr, icon_path.c_str(), IMAGE_ICON, 0,
                                    0, LR_LOADFROMFILE | LR_DEFAULTSIZE));
  Check(icon != nullptr, "Bundled application icon cannot be loaded");
  DestroyIcon(icon);

  const auto shortcut_path = programs / L"PiliPlusX.lnk";
  VerifyShortcut(shortcut_path, executable_path, icon_path);
  const auto original_write_time =
      std::filesystem::last_write_time(shortcut_path);
  Check(SUCCEEDED(InitializeAppIdentity(programs.c_str())),
        "Repeated initialization failed");
  Check(std::filesystem::last_write_time(shortcut_path) == original_write_time,
        "An already correct shortcut was unnecessarily rewritten");

  // Simulate an old registration and a stale shortcut after moving/upgrading.
  HKEY key = nullptr;
  Check(RegOpenKeyExW(HKEY_CURRENT_USER, registry_path.c_str(), 0,
                      KEY_SET_VALUE, &key) == ERROR_SUCCESS,
        "Could not open stale registration");
  const wchar_t stale_value[] = L"C:\\old location\\old.ico";
  const LSTATUS write_result = RegSetValueExW(
      key, L"IconUri", 0, REG_SZ, reinterpret_cast<const BYTE*>(stale_value),
      sizeof(stale_value));
  RegCloseKey(key);
  Check(write_result == ERROR_SUCCESS, "Could not simulate a stale icon path");
  for (const bool stale_paths : {false, true}) {
    ComPtr<IShellLinkW> shortcut;
    Check(SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr,
                                     CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(&shortcut))),
          "Could not create stale shortcut");
    // Also cover an old link with correct paths but no AppUserModelID.
    Check(SUCCEEDED(shortcut->SetPath(stale_paths
                                          ? L"C:\\old location\\PiliPlusX.exe"
                                          : executable_path.c_str())) &&
              SUCCEEDED(shortcut->SetIconLocation(
                  stale_paths ? stale_value : icon_path.c_str(), 0)),
          "Could not set stale shortcut paths");
    ComPtr<IPersistFile> file;
    Check(SUCCEEDED(shortcut.As(&file)) &&
              SUCCEEDED(file->Save(shortcut_path.c_str(), TRUE)),
          "Could not save stale shortcut");
    file.Reset();
    shortcut.Reset();
    Check(SUCCEEDED(InitializeAppIdentity(programs.c_str())),
          "Could not repair a stale application registration");
    VerifyShortcut(shortcut_path, executable_path, icon_path);
  }
  Check(RegistryString(registry_path, L"IconUri") == icon_path,
        "Stale icon path was not repaired");
}

}  // namespace

int main() {
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 1;
  int exit_code = 0;
  try {
    RunTests();
    std::cout << "Application identity checks passed\n";
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    exit_code = 1;
  }
  CoUninitialize();
  return exit_code;
}
