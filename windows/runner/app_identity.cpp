#include "app_identity.h"

#include <propkey.h>
#include <propvarutil.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <string>

namespace {

using Microsoft::WRL::ComPtr;

HRESULT GetExecutablePath(std::wstring& path) {
  constexpr DWORD kMaxPathLength = 32768;
  path.resize(MAX_PATH);
  for (;;) {
    const DWORD capacity = static_cast<DWORD>(path.size());
    const DWORD length = GetModuleFileNameW(nullptr, path.data(), capacity);
    if (length == 0) {
      return HRESULT_FROM_WIN32(GetLastError());
    }
    if (length < capacity) {
      path.resize(length);
      return S_OK;
    }
    if (capacity == kMaxPathLength) {
      return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
    }
    const DWORD next_capacity = capacity * 2;
    path.resize(next_capacity < kMaxPathLength ? next_capacity
                                               : kMaxPathLength);
  }
}

LSTATUS SetRegistryString(HKEY key, const wchar_t* name,
                          const std::wstring& value) {
  return RegSetValueExW(
      key, name, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()),
      static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
}

HRESULT RegisterAppMetadata(const std::wstring& icon_path) {
  const std::wstring registry_path =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAppUserModelId;
  HKEY key = nullptr;
  LSTATUS result = RegCreateKeyExW(HKEY_CURRENT_USER, registry_path.c_str(), 0,
                                   nullptr, REG_OPTION_NON_VOLATILE,
                                   KEY_SET_VALUE, nullptr, &key, nullptr);
  if (result != ERROR_SUCCESS) {
    return HRESULT_FROM_WIN32(result);
  }

  result = SetRegistryString(key, L"DisplayName", kAppDisplayName);
  if (result == ERROR_SUCCESS) {
    result = SetRegistryString(key, L"IconUri", icon_path);
  }
  RegCloseKey(key);
  return HRESULT_FROM_WIN32(result);
}

bool ShortcutMatches(IShellLinkW* shortcut, const std::wstring& executable_path,
                     const std::wstring& icon_path) {
  wchar_t path[32768];
  if (FAILED(shortcut->GetPath(path, ARRAYSIZE(path), nullptr, SLGP_RAWPATH)) ||
      CompareStringOrdinal(path, -1, executable_path.c_str(), -1, TRUE) !=
          CSTR_EQUAL) {
    return false;
  }
  int icon_index = 0;
  if (FAILED(shortcut->GetIconLocation(path, ARRAYSIZE(path), &icon_index)) ||
      icon_index != 0 ||
      CompareStringOrdinal(path, -1, icon_path.c_str(), -1, TRUE) !=
          CSTR_EQUAL) {
    return false;
  }
  ComPtr<IPropertyStore> properties;
  if (FAILED(shortcut->QueryInterface(IID_PPV_ARGS(&properties)))) {
    return false;
  }
  PROPVARIANT app_id;
  PropVariantInit(&app_id);
  const HRESULT result = properties->GetValue(PKEY_AppUserModel_ID, &app_id);
  const bool matches = SUCCEEDED(result) && app_id.vt == VT_LPWSTR &&
                       app_id.pwszVal != nullptr &&
                       wcscmp(app_id.pwszVal, kAppUserModelId) == 0;
  PropVariantClear(&app_id);
  return matches;
}

HRESULT EnsureAppShortcut(const std::wstring& executable_path,
                          const std::wstring& icon_path,
                          const wchar_t* programs_directory) {
  std::wstring shortcut_path;
  if (programs_directory != nullptr) {
    shortcut_path = programs_directory;
  } else {
    PWSTR programs_path = nullptr;
    const HRESULT result = SHGetKnownFolderPath(
        FOLDERID_Programs, KF_FLAG_CREATE, nullptr, &programs_path);
    if (FAILED(result)) {
      return result;
    }
    shortcut_path = programs_path;
    CoTaskMemFree(programs_path);
  }
  shortcut_path += std::wstring(L"\\") + kAppDisplayName + L".lnk";

  ComPtr<IShellLinkW> shortcut;
  HRESULT result = CoCreateInstance(
      CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shortcut));
  if (FAILED(result)) return result;
  ComPtr<IPersistFile> file;
  result = shortcut.As(&file);
  if (FAILED(result)) return result;

  if (SUCCEEDED(file->Load(shortcut_path.c_str(), STGM_READ)) &&
      ShortcutMatches(shortcut.Get(), executable_path, icon_path)) {
    return S_OK;
  }

  // Reuse a matching all-users installer shortcut. If a per-user shortcut
  // exists, update it instead, since Shell gives it precedence.
  if (programs_directory == nullptr &&
      GetFileAttributesW(shortcut_path.c_str()) == INVALID_FILE_ATTRIBUTES) {
    PWSTR common_programs_path = nullptr;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_CommonPrograms, 0, nullptr,
                                       &common_programs_path))) {
      const std::wstring common_shortcut_path =
          std::wstring(common_programs_path) + L"\\" + kAppDisplayName +
          L".lnk";
      CoTaskMemFree(common_programs_path);
      if (SUCCEEDED(file->Load(common_shortcut_path.c_str(), STGM_READ)) &&
          ShortcutMatches(shortcut.Get(), executable_path, icon_path)) {
        return S_OK;
      }
    }
  }

  // Create a fresh link so stale arguments or properties are not carried over.
  shortcut.Reset();
  result = CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                            IID_PPV_ARGS(&shortcut));
  if (FAILED(result)) return result;
  result = shortcut->SetPath(executable_path.c_str());
  if (FAILED(result)) return result;
  result = shortcut->SetWorkingDirectory(
      executable_path.substr(0, executable_path.find_last_of(L'\\')).c_str());
  if (FAILED(result)) return result;
  result = shortcut->SetDescription(kAppDisplayName);
  if (FAILED(result)) return result;
  result = shortcut->SetIconLocation(icon_path.c_str(), 0);
  if (FAILED(result)) return result;

  ComPtr<IPropertyStore> properties;
  result = shortcut.As(&properties);
  if (FAILED(result)) return result;
  PROPVARIANT app_id;
  result = InitPropVariantFromString(kAppUserModelId, &app_id);
  if (FAILED(result)) return result;
  result = properties->SetValue(PKEY_AppUserModel_ID, app_id);
  PropVariantClear(&app_id);
  if (FAILED(result)) return result;
  result = properties->Commit();
  if (FAILED(result)) return result;
  result = shortcut.As(&file);
  if (FAILED(result)) return result;
  result = file->Save(shortcut_path.c_str(), TRUE);
  if (SUCCEEDED(result)) {
    SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW | SHCNF_FLUSHNOWAIT,
                   shortcut_path.c_str(), nullptr);
  }
  return result;
}

}  // namespace

HRESULT InitializeAppIdentity(const wchar_t* programs_directory) {
  // AppMediaId on SMTC's DisplayUpdater identifies media; it does not register
  // the application identity that Windows uses to resolve its name and icon.
  const HRESULT process_result =
      SetCurrentProcessExplicitAppUserModelID(kAppUserModelId);
  std::wstring executable_path;
  const HRESULT path_result = GetExecutablePath(executable_path);
  if (FAILED(path_result)) {
    return FAILED(process_result) ? process_result : path_result;
  }
  // Use a standalone image and refresh its absolute path on every launch so
  // portable builds continue to work after moving to another directory.
  const std::wstring icon_path =
      executable_path.substr(0, executable_path.find_last_of(L'\\')) +
      L"\\data\\app_icon.ico";
  const HRESULT metadata_result = RegisterAppMetadata(icon_path);
  const HRESULT shortcut_result =
      EnsureAppShortcut(executable_path, icon_path, programs_directory);
  if (FAILED(process_result)) return process_result;
  return FAILED(metadata_result) ? metadata_result : shortcut_result;
}
