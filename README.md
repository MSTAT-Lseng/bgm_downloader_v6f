<p align="center">
  <img src="icon.png" alt="番剧下载图标" width="96" height="96" />
</p>

<h1 align="center">番剧下载 Android 端</h1>

<p align="center">
  番剧信息浏览与插件化看番工具的 Android 客户端，基于 Flutter 开发。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/%20-Android-555555?logo=android&logoColor=white&labelColor=green" alt="Android">
  <img src="https://img.shields.io/static/v1?label=%20&message=Flutter%2FDart&color=555555&logo=flutter&logoColor=white&labelColor=027DFD" alt="Flutter/Dart">
  <img src="https://img.shields.io/github/license/MSTAT-Lseng/bgm_downloader_v6f?label=%20&color=555555&logo=opensourceinitiative&logoColor=white&labelColor=007EC6" alt="License">
  <a href="https://mstat.top/bgm_downloader/" target="_blank" rel="noopener noreferrer">
    <img src="https://img.shields.io/static/v1?label=%20&message=Website&color=555555&logo=safari&logoColor=white&labelColor=8957E5" alt="Website">
  </a>
</p>

## 应用截图

以下截图目前沿用自 iOS 原生工程（`bgm_downloader_v6i`）作为功能界面参考，Android 端界面布局与交互基本一致（待替换为 Android 实机截图）。

<table>
  <tr>
    <td align="center">
      <img src="docs/Screenshots/1_calendar.JPG" alt="番剧日历" width="260" /><br />
      <sub>番剧日历</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/2_favorite.JPG" alt="番剧收藏" width="260" /><br />
      <sub>番剧收藏</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/3_source.JPG" alt="搜索源管理" width="260" /><br />
      <sub>搜索源管理</sub>
    </td>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/Screenshots/4_detail.JPG" alt="番剧详情与吐槽" width="260" /><br />
      <sub>番剧详情与吐槽</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/5_search.JPG" alt="番剧搜索" width="260" /><br />
      <sub>番剧搜索</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/6_play.JPG" alt="播放与选集" width="260" /><br />
      <sub>播放与选集</sub>
    </td>
  </tr>
</table>

## 软件介绍

**番剧下载**是一个看番工具。软件本身不包含任何影视资源，只负责提供番剧信息浏览、本地收藏管理以及一套可扩展的搜索源解析与播放框架。

主要功能：

- **番剧日历与搜索**：接入 Bangumi（番组计划）数据，按星期查看每日新番放送，支持关键词搜索条目。
- **详情与吐槽**：查看番剧简介、标签、评分以及 Bangumi 吐槽区，支持吐槽筛选与评分状态展示。
- **本地收藏**：支持记录收藏状态、个人评分和备注，全部保存在本地，不需要登录账号。
- **插件化搜索源**：支持从本地 `.zip` 文件、远程链接或推荐列表导入搜索源模块，支持排序、启停、在线检查更新、Ed25519 防篡改签名校验以及按模块隔离的持久化存储与 Cookie 验证。
- **内置播放器与 WebView 回退**：使用 `video_player`（Android ExoPlayer / Media3）+ `chewie` 播放搜索源解析出的视频流，支持线路切换、选集、倍速与全屏播放；未提供原生解析的阶段自动回退至内置 WebView（`flutter_inappwebview`），支持注入去广告与页面美化脚本。
- **首次引导与辅助工具**：提供首次启动引导与一键安装推荐模块、与 iOS 端兼容的收藏/搜索源/URL 重写规则打包导入导出、非 WebView 请求的正则 URL 重写、Android 系统代理自动桥接、本地分级运行日志查看与导出、应用内自动/手动更新检查、开源许可证查看以及 WebView 缓存清理。

## 构建与运行

### 环境要求

- Flutter SDK（Dart SDK `^3.14.4`）
- Android SDK 与 Java 17

### 常用命令

```bash
# 拉取依赖
flutter pub get

# 调试运行 / 构建 Debug APK
flutter run
flutter build apk --debug

# 构建 Release APK（需先配置签名）
flutter build apk --release
```

### Release 签名与分包说明

- 构建 Release 包前，需要在项目根目录准备 `key.properties`（配置 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`）以及对应的密钥库文件；缺少签名配置时 Release 构建会中止，Debug 构建不受影响。
- `android/app/build.gradle.kts` 已在 Release 构建中默认启用按 ABI 分包，执行 `flutter build apk --release` 后会在 `build/app/outputs/flutter-apk/` 生成 `app-arm64-v8a-release.apk`、`app-armeabi-v7a-release.apk`、`app-x86_64-release.apk`，并自动复制一份 `app-release.apk`（`arm64-v8a` 兼容别名）。

## 二次开发注意事项

如果你想自己编译、魔改或者基于这个工程做二次开发，下面几件事建议提前留意：

1. **平台与依赖**
   - 当前工程仅维护 **Android** 平台（`android/`），desktop 与 iOS 均不在支持范围内（iOS 已有原生工程 `bgm_downloader_v6i`）。
   - 版本号与版本代码只在 `pubspec.yaml` 中声明一次（当前为 `6.0.1+6010`），Android Gradle 会直接从这里读取。
   - 核心第三方依赖包括：`video_player` + `chewie`（播放器）、`dio` + `html` + `charset`（HTTP、HTML DOM 与字符集解码）、`flutter_js` + `native_synchronization`（QuickJS 脚本沙箱与跨 Isolate 同步桥接）、`flutter_inappwebview`（内置 WebView 与 Cookie 验证）、`crypto` + `cryptography`（哈希与 Ed25519 签名校验）、`archive`（ZIP）、`yaml`（YAML）、`dart:convert`（JSON）、`path_provider` + `shared_preferences`（本地存储与偏好）、`liquid_glass_widgets`（UI 组件）。新增依赖前建议先确认依赖边界。

2. **项目结构与模块边界**
   - 入口为 `lib/main.dart`，应用壳位于 `lib/app/`（负责底部四 Tab 组装、首次引导/更新检查调度以及通过 `SystemProxy.dart` + `MainActivity.kt` 桥接 Android 系统代理）。
   - 业务代码按模块拆分在 `lib/modules/` 下，共 13 个独立模块：`BgmCore`、`BgmLogger`、`BgmCalendar`、`BgmSubjectDetail`、`BgmComments`、`BgmSearch`、`BgmFavorite`、`BgmSourceParser`、`BgmSourceModule`、`BgmSettings`、`BgmImportExport`、`BgmURLRewrite`、`BgmOnboarding`。
   - 详细架构与模块依赖关系见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)，播放器集成说明见 [`docs/PlayerIntegration.md`](docs/PlayerIntegration.md)，各模块也有对应的英文说明文档放在 `docs/` 下。
   - 如果你打算配合 AI 编程工具修改代码，根目录的 [`AGENTS.md`](AGENTS.md) 里写了模块边界、依赖规范和编码约定（例如 UI 文案用中文、代码注释与模块文档用英文等），可以直接让工具参考。

3. **自行分发前需要修改的配置**
   - **包名与通道前缀**：默认包名为 `m20.bgm.downloader.v5`（位于 `android/app/build.gradle.kts` 的 `namespace` 与 `applicationId`，原生 `MethodChannel` 也使用该前缀），正式分发前请改成你自己的包名和签名配置。
   - **官网、仓库与更新检查**：设置页中的官网链接、GitHub 主页链接（[bgm_downloader_v6f](https://github.com/MSTAT-Lseng/bgm_downloader_v6f)）以及 Android 更新检查接口（`https://mstat.top/bgm_downloader/update_v6/android.json`）目前指向原作者服务；自己维护分支时记得替换对应地址。更新清单格式参考 [`ServerConfig/app-update.json.example`](ServerConfig/app-update.json.example)。
   - **推荐模块列表**：首次启动引导和“安装推荐模块”默认从远端拉取 `preset_list.json`（定义在 `BgmOnboarding` 模块），需要独立维护模块源时可替换该地址。
   - **应用图标**：根目录 `icon.png` 是原始图标，可配合 `tool/gen_app_icon.py` 生成各分辨率 Android 图标资源。

## 搜索源模块开发

搜索源模块是一个 `.zip` 压缩包，核心文件就两个：

- `manifest.yaml`：声明模块名称、包名、版本号、更新地址、请求模板以及支持的能力。
- `script.js`（可选）：运行在脚本沙箱里的解析脚本，引擎内置了 HTML DOM 解析（`html`）、网络请求（`http`）、按模块隔离的持久化存储（`storage` / `cookies`）以及常用编解码与哈希工具（`codec`）。

模块能力采用**三级渐进式回退**设计（搜索 → 选集 → 视频流解析）。每一级都可以按站点情况自由决定是写原生 JS 解析，还是直接交给内置 WebView 加载网页；WebView 模式下还可以挂接独立的 `.js` 文件用来去广告或美化页面。如果目标站有反爬或人机验证，也可以通过配置 `requiresCookieVerification` 唤起验证网页，拿到 Cookie 后再继续原生解析。

### 推荐方式：许愿式编程

不用从头啃完整个规范，直接把项目里的开发文档发给常用的 AI 工具（如 Claude、ChatGPT、Gemini 等）来生成模块是最省事的：

1. 将 [`docs/SOURCE_MODULE_DEVELOPER_GUIDE.md`](docs/SOURCE_MODULE_DEVELOPER_GUIDE.md)（或中文版 [`docs/SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md`](docs/SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md)）作为上下文发给 AI；如果需要兼顾 Android / Flutter 端兼容，建议一并附上 [`docs/SOURCE_MODULE_FLUTTER_DIFFERENCES.md`](docs/SOURCE_MODULE_FLUTTER_DIFFERENCES.md)。
2. 把目标网站的搜索页、详情页、播放页的网页源码（或抓包接口结构）贴给 AI，告诉它你希望做到哪一级（比如只做 WebView 去广告，或者三段全原生解析）。
3. 让 AI 按文档规范生成 `manifest.yaml` 和 `script.js`，打包成 `.zip` 后直接导入 App 测试。

**调试小提示**：脚本里可以直接用 `console.log` / `console.error` 输出调试信息，运行后在 App 的 **设置 → 查看日志** 中筛选 `BgmSourceParser` 模块就能看到完整日志和报错堆栈，发回给 AI 修 Bug 非常方便。

如果想手动编写或给模块加 Ed25519 防篡改签名、配置远端自动更新，文档第 6、7 节有完整示例和打包脚本。

### Android / Flutter 端运行时说明

Android 端已完整实现搜索源运行环境：脚本在独立后台 Isolate 中基于 QuickJS（`flutter_js`）运行，DOM 解析基于 Dart `html` 包，内置浏览器与 Cookie 验证基于 `flutter_inappwebview`。与 iOS 端（JavaScriptCore + SwiftSoup + FSPlayer）的主要差异如下（完整清单见 [`docs/SOURCE_MODULE_FLUTTER_DIFFERENCES.md`](docs/SOURCE_MODULE_FLUTTER_DIFFERENCES.md)）：

- **环境识别**：Flutter 端额外注入了 `env.runtime === "flutter"` 与 `env.htmlEngine === "dart-html"`（iOS 端均为 `undefined`）。
- **CSS 选择器**：不支持 jsoup 扩展选择器（如 `:contains()`、`:eq()`、`:matches()`）以及 `:nth-child(even/odd/An+B)`、`*-of-type`、`:has()` 等，建议用标准选择器配合 JS 过滤以保证双端兼容。
- **JS 与网络细节**：QuickJS 未内置 `Intl`，且 `dio` 会将响应头键名转为小写，建议统一使用 `res.header("Content-Type")` 忽略大小写读取；字符集解码暂不包含 `Big5`。
- **视频格式兼容**：内置原生播放器基于 Android ExoPlayer / Media3，相比 iOS 端 FFmpeg 对非常规封装与编码的兼容性更严格。

## 鸣谢

- [Bangumi (番组计划)](https://bgm.tv/) — 提供番剧日历、搜索、条目详情与吐槽数据
- [bgm_downloader_v6i](https://github.com/MSTAT-Lseng/bgm_downloader_v6i) — iOS 原生工程，本工程的设计与文档来源
- [video_player](https://pub.dev/packages/video_player) / [chewie](https://pub.dev/packages/chewie) — 视频播放与控制层
- `flutter_js`（QuickJS） / `native_synchronization` — JS 脚本沙箱与跨 Isolate 同步桥接
- `flutter_inappwebview` — 内置 WebView、Cookie 验证与脚本注入
- [dio](https://pub.dev/packages/dio) / [html](https://pub.dev/packages/html) / `charset` — 网络请求、HTML DOM 解析与字符集解码
- `crypto` / `cryptography` — 哈希计算与 Ed25519 签名校验
- [archive](https://pub.dev/packages/archive) / `yaml` — ZIP 归档处理与 YAML 清单解析
- `path_provider` / `shared_preferences` — 本地存储与偏好设置
- [liquid_glass_widgets](https://pub.dev/packages/liquid_glass_widgets) — UI 组件库

## 免责声明

本项目仅用于技术学习与交流，应用本身不提供、不存储、不分发任何视频或版权内容。搜索源模块由用户自行编写或从第三方获取，使用本软件及第三方模块所产生的一切后果与法律责任均由使用者自行承担。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 协议开源。
