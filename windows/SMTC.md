# Windows SMTC 应用名称与图标

Windows 通过应用的 AppUserModelID 查找媒体会话所属应用的名称和图标。
`DisplayUpdater.AppMediaId` 和 Android 的通知配置不负责注册 Windows 应用身份。

程序在创建 Flutter 窗口及媒体服务之前设置进程 AppUserModelID
`com.example.piliplusx`，并更新当前用户的注册信息：

```text
HKCU\Software\Classes\AppUserModelId\com.example.piliplusx
  DisplayName = PiliPlusX
  IconUri     = <程序目录>\data\app_icon.ico
```

开始菜单、桌面和开机启动快捷方式使用相同的 AppUserModelID。
便携版首次启动会创建当前用户的开始菜单快捷方式 `PiliPlusX.lnk`；
移动目录后重新启动会更新快捷方式和图标路径。
若安装器已有指向当前程序的匹配快捷方式，则直接复用。
注册失败只输出调试信息，不阻止程序启动和播放。

## 自动检查

在 Windows 的 Visual Studio 开发环境中运行：

```powershell
cmake -S test/windows -B build/windows-identity-tests
cmake --build build/windows-identity-tests --config Release
ctest --test-dir build/windows-identity-tests -C Release --output-on-failure
```

原生测试使用临时注册表和临时快捷方式目录，不修改用户已有的应用身份或开始菜单。
检查进程身份、显示名称、可加载的图标、快捷方式属性、重复初始化，以及旧路径修复。
同一测试还会从带中文和空格的目录再次运行，验证路径不依赖工作目录。
Windows 构建工作流会先执行这些测试。

## 实机验收

1. 完全退出旧版本，安装新版本或解压便携版后启动，播放一个视频。
2. 打开 Windows 系统媒体控制面板，确认应用名称为 `PiliPlusX`，应用图标正确，
   视频封面和播放/暂停仍正常。
3. 关闭程序，将便携版整个目录移动到包含中文和空格的新路径，重新启动并播放，
   确认名称、图标和开始菜单快捷方式仍正确。
4. 安装版从开始菜单和桌面启动分别验证，并确认已固定到任务栏的旧图标是否需要
   取消固定后重新固定，以刷新旧快捷方式属性。

可用以下命令检查注册信息：

```powershell
Get-ItemProperty 'HKCU:\Software\Classes\AppUserModelId\com.example.piliplusx'
```
