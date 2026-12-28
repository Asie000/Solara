# Solara

本地优先的视频片库与播放器，界面与交互参考 Venera 原版，基于 Flutter 构建。

## 当前能力

- 三库 SQLite：`user_data.db`、`local_library.db`、`cache.db`
- 统一 PRAGMA、版本迁移、FTS5 检索、WAL 并发
- 本地文件夹增量扫描、片目分组、同名字幕挂载
- `media_kit` 元数据探测、WebP 缩略图、mpv 本地播放与 ASS 字幕渲染
- 播放进度每 5 秒落盘，暂停与退出时立即保存
- Venera 风格导航、首页、片库、探索榜单、分类筛选、目录树、设置与详情页
- 视频源发现协议：探索/排期、静态/动态分类、联动筛选、传统分页/游标分页、横竖封面
- 动态分类缓存 24 小时、首屏内容缓存 15 分钟、筛选快捷入口置顶
- 快速切换筛选时使用请求代次丢弃过期响应
- 仅监听 `127.0.0.1` 的本地流媒体代理：Token 隔离、Header 注入、Range/If-Range 透传、重定向跟随
- HLS 动态重写：相对切片、子清单、加密 Key、Map URI 全部代理化，并支持正则广告切片过滤
- MacCMS JSON 视频源：榜单、动态分类、分页、详情、多线路选集、GBK/JSONP 兼容与代理播放
- 设置页可添加、移除并持久化多个 MacCMS 视频源，探索与分类页按源过滤和切换
- WebDAV 与 Alist 视频源：认证、目录树、分页、实时解析与代理播放
- QuickJS 插件沙箱：`Host.http/html/cookie/crypto/kv`、`Host.bridge.ytDlp`、脚本/订阅导入与更新
- 插件隔离：独立运行时、32 MB 内存上限、5 秒执行中断、按来源隔离 Cookie 与 KV
- 离线下载：HTTP Range 断点续传、HLS 分片/密钥/Map 下载、暂停恢复、可选 ffmpeg 无损封装
- WebDAV 增量同步：`ATTACH DATABASE`、LWW 合并、软删除、WAL checkpoint、快照上传与原子 `MOVE`
- Bilibili：WBI 签名、榜单/分区/搜索、多 P、DASH 虚拟 MPD、XML/Protobuf 弹幕与弹幕渲染
- YouTube：可选 `yt-dlp` 桥接，搜索、直链解析、DASH 代理与可用格式下载
- 聚合搜索：本地片库 + MacCMS + 插件 + Bilibili + YouTube 并发搜索，单源失败互不影响
- 远程历史续播：按来源恢复上次线路、集数与毫秒进度，并自动续播
- 聚合搜索与 Alist/WebDAV 目录分页：支持触底加载和显式“加载更多”
- 下载页、首页收藏封面预览/本地检索与 FTS5 收藏
- 播放器弹幕设置：总开关、透明度、字号、关键词屏蔽并持久化
- 外部工具管理：`ffmpeg`/`yt-dlp` 状态检测、手动路径与运行时重检
- 通用 Cookie 字符串导入、登录状态检测与按来源隔离的 KV 参数管理
- `stream_cache` 播放详情缓存：MacCMS、插件、Alist、Bilibili、yt-dlp 15 分钟复用
- Bilibili/YouTube DASH 双流下载：独立下载视频流与音频流后由 ffmpeg 无损封装 MP4
- 存储诊断覆盖插件、Cookie/KV、下载分片、分类缓存和首屏缓存

## 运行

```powershell
flutter pub get
flutter run -d windows
```

演示片段不再随安装包无条件打包（原 `assets/demo/` 已移至 `tool/demo_media/`，仅供本地开发测试）。
凭据（WebDAV 密码/Token）与插件 Cookie 在 Windows 上使用 DPAPI 加密后落盘。

可选工具：

- `ffmpeg`：HLS 下载完成后无损封装为 MP4；未安装时保留可直接播放的本地 HLS 包
- `yt-dlp`：启用 YouTube 搜索与解析；也可用 `SOLARA_YTDLP` 指定可执行文件
- `SOLARA_FFMPEG`：指定 ffmpeg 可执行文件

## 验证

```powershell
flutter analyze
flutter build windows --debug
flutter test
```

先构建 Windows 再运行测试，插件测试会自动使用构建产物中的
`flutter_qjs_plugin.dll` 验证真实 QuickJS 运行时。

## 目录

```text
lib/src/data/       三库、迁移、本地片库仓库
lib/src/discovery/  探索/分类协议、缓存、筛选状态机、目录树、置顶入口
lib/src/downloads/  下载状态机、Range/HLS 下载、封装与本地入库
lib/src/plugins/    QuickJS 沙箱、宿主桥接、插件仓库与来源适配
lib/src/media/      媒体命名、探测与缩略图
lib/src/proxy/      HLS 重写、Token 注册表与本地流媒体代理
lib/src/services/   扫描、播放进度、页面状态编排
lib/src/sync/       WebDAV 增量同步与 LWW 合并
lib/src/ui/         Venera 风格页面与通用组件
tool/               本地 MacCMS 与 Referer 校验的端到端测试夹具
```

插件脚本协议与示例见 [docs/PLUGIN.md](docs/PLUGIN.md) 和
[examples/video_source_example.js](examples/video_source_example.js)。
