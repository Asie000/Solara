# Solara 视频插件协议

插件是单个 JavaScript 文件，在独立 QuickJS 运行时中执行。脚本通过全局
`Solara.registerSource(definition)` 注册一个来源；不能直接访问文件系统或进程。

## 来源定义

```js
Solara.registerSource({
  key: "example",
  name: "示例源",
  version: "1.0.0",
  explore: [
    { id: "latest", title: "最新", type: "feed", aspectRatio: "16:9" }
  ],
  categories: [
    {
      id: "catalog",
      title: "分类",
      mode: "filter",
      aspectRatio: "2:3",
      isDynamic: true
    }
  ],
  async getCategories(categoryId) {
    return [
      {
        key: "type",
        label: "类型",
        defaultValue: "all",
        options: [
          { value: "all", label: "全部" },
          { value: "movie", label: "电影" }
        ]
      }
    ];
  },
  async getExplore(request) {
    // request: { exploreId, subTabId, page, cursor }
    return { items: [], hasMore: false, nextPage: null, nextCursor: null };
  },
  async getSchedule(request) {
    // request: { exploreId }
    return { 1: [], 2: [], 3: [], 4: [], 5: [], 6: [], 7: [] };
  },
  async getCategory(request) {
    // request: { categoryId, filters, path, page, cursor }
    return { items: [], hasMore: false };
  },
  async search(request) {
    // request: { keyword, page, filters }
    return { items: [], hasMore: false };
  },
  async getDetail(videoId) {
    return {
      title: "标题",
      coverUrl: "https://example.com/cover.jpg",
      description: "简介",
      baseUrl: "https://example.com/",
      headers: { Referer: "https://example.com/" },
      playLines: [
        {
          name: "线路一",
          episodes: [
            { name: "正片", url: "/video.mp4", headers: {} }
          ]
        }
      ]
    };
  }
});
```

`VideoCard` 字段支持 `videoId/title/coverUrl/aspectRatio/author/durationText/`
`statusBadge/rank/statText/updatedAtText/isDirectory/payload`。目录模式条目需要
`isDirectory: true` 与 `payload.directoryPath`。

## Host API

- `Host.http(request)`：原生 HTTP/HTTPS 请求，返回 Promise。
  `request` 支持 `url/method/headers/data/timeout/responseType/followRedirects`；`responseType: "bytes"`
  时返回 ArrayBuffer。自动携带该插件隔离 Cookie。默认拦截回环、内网、链路本地地址，重定向逐跳校验，响应体上限 32 MB。
- `Host.html(source)`：原生 HTML 解析，返回 `HtmlDocument`，支持
  `querySelector/querySelectorAll/getElementById`，元素支持
  `text/innerHTML/attributes/attr/tagName/classes/children/parentElement/`
  `nextElementSibling/previousElementSibling`。
- `Host.cookie.get/set/delete/clear`：按 `sourceKey` 隔离并持久化 Cookie。
- `Host.crypto`：`md5/sha1/sha256/sha512/digest/hmac/base64Encode/base64Decode/aes`。
- `Host.kv.get/set/delete/keys`：按 `sourceKey` 隔离的 JSON KV，单值上限 256 KB。
- `Host.bridge.ytDlp(url)`：桌面端已安装 `yt-dlp` 时返回 `--dump-single-json` 结果。
  仅接受公网 http/https URL，且永不携带用户全局配置的 Cookie。
- `Host.log(message)`：写入宿主调试日志。

视频源还可实现可选的 `checkLogin()` 处理器。返回布尔值或
`{ loggedIn: true/false }`，宿主设置页的“检测登录”按钮会调用它。Cookie 字符串
由设置页导入到隔离的 Cookie Jar，`Host.http` 与播放请求会自动携带。

## 安全边界

- 每个插件拥有独立 QuickJS 上下文，不能访问其他插件的 Cookie/KV。
- 默认 32 MB 内存上限、5 秒 CPU 中断时间与 512 KB 栈上限。
- 脚本大小上限 2 MB，Source Key 仅允许字母、数字、`.`、`-`、`_`。
- 宿主不注入文件系统、SQLite 或任意进程执行能力。
- Cookie 的 `domain` 必须与请求主机满足 RFC 6265 域匹配（禁止跨站写入与顶级域污染）。
- 插件 Cookie 落盘使用 Windows DPAPI 加密。
