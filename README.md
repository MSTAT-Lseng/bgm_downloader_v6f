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
  <img src="https://img.shields.io/github/license/MSTAT-Lseng/bgm_downloader_v6i?label=%20&color=555555&logo=opensourceinitiative&logoColor=white&labelColor=007EC6" alt="License">
  <a href="https://mstat.top/bgm_downloader/" target="_blank" rel="noopener noreferrer">
    <img src="https://img.shields.io/static/v1?label=%20&message=Website&color=555555&logo=safari&logoColor=white&labelColor=8957E5" alt="Website">
  </a>
</p>

## 应用截图

以下截图来自 iOS 原生工程（`bgm_downloader_v6i`），用于说明功能目标；Android 端界面尚未实现。

<table>
  <tr>
    <td align="center">
      <img src="docs/Screenshots/1_calendar.PNG" alt="番剧日历" width="260" /><br />
      <sub>番剧日历</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/2_favorite.PNG" alt="番剧收藏" width="260" /><br />
      <sub>番剧收藏</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/3_source.PNG" alt="搜索源管理" width="260" /><br />
      <sub>搜索源管理</sub>
    </td>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/Screenshots/4_detail.PNG" alt="番剧详情与吐槽" width="260" /><br />
      <sub>番剧详情与吐槽</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/5_search.PNG" alt="番剧搜索" width="260" /><br />
      <sub>番剧搜索</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/6_play.PNG" alt="播放与选集" width="260" /><br />
      <sub>播放与选集</sub>
    </td>
  </tr>
</table>

## 软件介绍

**番剧下载**是一个看番工具。软件本身不包含任何影视资源，只负责提供番剧信息浏览、本地收藏管理以及一套可扩展的搜索源解析与播放框架。

主要功能（设计目标，Android 端目前仅有模块骨架与 `TODO` 占位）：

- **番剧日历与搜索**：接入 Bangumi（番组计划）数据，按星期查看每日新番放送，支持关键词搜索条目。
- **详情与吐槽**：查看番剧简介、标签、评分以及 Bangumi 吐槽区。
- **本地收藏**：支持记录收藏状态、个人评分和备注，全部保存在本地，不需要登录账号。
- **插件化搜索源**：通过导入 `.zip` 格式的搜索源模块来扩展看番来源，支持排序、启停、在线检查更新以及签名校验。
- **内置播放器**：使用 `video_player` + `chewie` 播放搜索源解析出的视频流。
- **辅助工具**：提供收藏/搜索源/URL 重写规则的打包导入导出、非 WebView 请求的正则 URL 重写、本地运行日志查看与导出，以及 WebView 缓存清理。

## 二次开发注意事项

如果你想自己编译、魔改或者基于这个工程做二次开发，下面几件事建议提前留意：

1. **环境与依赖**
   - 需要 Flutter SDK（Dart 3）。当前工程只在 **Android** 平台维护，desktop 与 iOS 均不在支持范围内（iOS 已有原生工程 `bgm_downloader_v6i`）。
   - 版本号与版本代码只在 `pubspec.yaml` 中声明一次（`version: 6.0.1+6010`），Android 构建会从这里读取。
   - 第三方库限定为：`video_player` + `chewie`（播放器）、`dio` + `html`（HTTP 与 HTML 解析）、`archive`（ZIP）、`dart:convert`（JSON）、`yaml`（YAML）、`liquid_glass_widgets`（UI 组件）。新增依赖需要先征得同意。

2. **项目结构与模块边界**
   - 业务代码全部拆在 `lib/modules/` 目录下，按模块独立维护（日历、详情、吐槽、搜索、收藏、搜索源解析器、搜索源管理、设置、导入导出、URL 重写、日志、首次引导），`lib/app/` 只负责组装页面和注入回调。
   - 详细架构与模块依赖关系可以看 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)，各模块也有对应的说明文档放在 `docs/` 下。
   - 如果你打算配合 AI 编程工具修改代码，根目录的 [`AGENTS.md`](AGENTS.md) 里写了模块边界和编码约定（例如 UI 文案用中文、代码注释和模块文档用英文等），可以直接让工具参考。

3. **自行分发前需要修改的配置**
   - **包名**：默认包名为 `m20.bgm.downloader.v5`（`android/app/build.gradle.kts` 的 `namespace` 与 `applicationId`），真机调试或正式打包前请改成你自己的包名和签名配置。
   - **官网与更新检查**：设置页中的官网链接以及应用更新检查接口目前指向原作者服务器；如果自己维护分支，记得改掉对应地址。更新配置格式参考 [`ServerConfig/app-update.json.example`](ServerConfig/app-update.json.example)。
   - **推荐模块列表**：首次启动引导和“安装推荐模块”默认从远端拉取 `preset_list.json`（定义在 `BgmOnboarding` 模块），需要独立维护模块源的话可以替换该地址。
   - **应用图标**：根目录 `icon.png` 是原始图标。

## 搜索源模块开发

搜索源模块是一个 `.zip` 压缩包，核心文件就两个：

- `manifest.yaml`：声明模块名称、包名、版本号、更新地址、请求模板以及支持的能力。
- `script.js`（可选）：运行在脚本沙箱里的解析脚本，引擎内置了 HTML DOM 解析（`html`）、网络请求（`http`）、按模块隔离的持久化存储（`storage` / `cookies`）以及常用编解码与哈希工具（`codec`）。

模块能力采用**三级渐进式回退**设计（搜索 → 选集 → 视频流解析）。每一级都可以按站点情况自由决定是写原生 JS 解析，还是直接交给内置 WebView 加载网页；WebView 模式下还可以挂接独立的 `.js` 文件用来去广告或美化页面。如果目标站有反爬或人机验证，也可以通过配置 `requiresCookieVerification` 唤起验证网页，拿到 Cookie 后再继续原生解析。

### 推荐方式：许愿式编程

不用从头啃完整个规范，直接把项目里的开发文档发给常用的 AI 工具（如 Claude、ChatGPT、Gemini 等）来生成模块是最省事的：

1. 将 [`docs/SOURCE_MODULE_DEVELOPER_GUIDE.md`](docs/SOURCE_MODULE_DEVELOPER_GUIDE.md)（或中文版 [`docs/SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md`](docs/SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md)）作为上下文发给 AI。
2. 把目标网站的搜索页、详情页、播放页的网页源码（或抓包接口结构）贴给 AI，告诉它你希望做到哪一级（比如只做 WebView 去广告，或者三段全原生解析）。
3. 让 AI 按文档规范生成 `manifest.yaml` 和 `script.js`，打包成 `.zip` 后直接导入 App 测试。

**调试小提示**：脚本里可以直接用 `console.log` / `console.error` 输出调试信息，运行后在 App 的 **设置 → 查看日志** 中筛选 `BgmSourceParser` 模块就能看到完整日志和报错堆栈，发回给 AI 修 Bug 非常方便。

如果想手动编写或给模块加 Ed25519 防篡改签名、配置远端自动更新，文档第 6、7 节有完整示例和打包脚本。

> Android 端注意：脚本沙箱与内置 WebView 的具体实现尚未确定（见 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) 的待定事项），模块格式以开发文档为准。

## 鸣谢

- [Bangumi (番组计划)](https://bgm.tv/) — 提供番剧日历、搜索、条目详情与吐槽数据
- [bgm_downloader_v6i](https://github.com/MSTAT-Lseng/bgm_downloader_v6i) — iOS 原生工程，本工程的设计与文档来源
- [video_player](https://pub.dev/packages/video_player) / [chewie](https://pub.dev/packages/chewie) — 视频播放
- [dio](https://pub.dev/packages/dio) / [html](https://pub.dev/packages/html) — 网络请求与 HTML 解析
- [archive](https://pub.dev/packages/archive) — ZIP 归档处理
- [liquid_glass_widgets](https://pub.dev/packages/liquid_glass_widgets) — UI 组件库

## 免责声明

本项目仅用于技术学习与交流，应用本身不提供、不存储、不分发任何视频或版权内容。搜索源模块由用户自行编写或从第三方获取，使用本软件及第三方模块所产生的一切后果与法律责任均由使用者自行承担。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 协议开源。
