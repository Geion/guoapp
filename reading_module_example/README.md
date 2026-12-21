# 阅读模块格式说明

阅读模块和影视站源模块一样，由用户手动添加：打开 **阅读 › 右上角模块图标**（或 **我的 › 阅读模块**），点「选择本地文件」选一个 zip，或点「输入下载地址」填 zip 的 http/https 地址。安装前会显示模块名称、版本、类型、书目数量和将要访问的域名，确认后安装；已安装模块可开关启用、卸载，同 id 再次安装会覆盖旧版本。

## 包结构

zip 根目录（或唯一一层文件夹内）放：

```
manifest.json
catalog.json
cover.png            （可选，封面）
chapters/1.txt       （可选，小说正文文件）
pages/1.png          （可选，漫画图片）
```

包大小上限 64 MB，解压后上限 256 MB。

## manifest.json

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `id` | 是 | 小写字母、数字、`_`、`-`，最长 32 个字符，全局唯一 |
| `name` | 是 | 显示名称 |
| `version` | 否 | 如 `1.0.0` |
| `description` | 否 | 一句话说明 |
| `runtime` | 是 | 固定 `"reading"`（影视模块是 `"js"`，两者不要混装） |
| `api` | 是 | 固定 `1` |
| `type` | 是 | `novel` / `comic` / `both` |
| `adult` | 是 | 是否限制级内容，`true` / `false` |
| `hosts` | 否 | 允许访问的域名列表，如 `["cdn.example.com", "*.example.com"]`。catalog 里出现 http/https 地址时，域名必须在此声明，否则拒绝加载 |
| `capabilities` | 否 | 如 `["search"]` |

## catalog.json

```json
{
  "books": [
    {
      "id": "book-1",
      "title": "书名",
      "author": "作者",
      "kind": "novel",
      "cover": "cover.png",
      "intro": "简介",
      "chapters": [
        {"id": "1", "title": "第一章", "text": "正文直接写在这里"},
        {"id": "2", "title": "第二章", "textFile": "chapters/2.txt"},
        {"id": "3", "title": "第三章", "textUrl": "https://cdn.example.com/3.txt"}
      ]
    },
    {
      "id": "comic-1",
      "title": "漫画名",
      "author": "作者",
      "kind": "comic",
      "cover": "https://cdn.example.com/cover.jpg",
      "intro": "简介",
      "chapters": [
        {"id": "1", "title": "第 1 话", "pages": ["pages/1.png", "https://cdn.example.com/p2.jpg"]}
      ]
    }
  ]
}
```

- 小说章节正文三选一：`text`（内嵌）、`textFile`（包内文件，UTF-8/GBK 均可）、`textUrl`（远程纯文本或 HTML，域名须在 `hosts` 声明）。
- 漫画 `pages` 是图片路径列表，包内相对路径或 https 地址（域名须声明），按列表顺序翻页。
- `cover` 同理，包内路径或 https 地址。
- 书 `id` 在模块内唯一；加入书架后按 `模块 id + 书 id` 记进度，模块更新时不要改已发布的书 id。

## 示例

`example-reading/` 是可直接打包的示例（一本三章原创短篇 + 一本三页示例漫画，不访问网络）。把该文件夹内的文件压成 zip 即可手动添加试用；仓库交付时另附打好的 `example-reading.zip`。

## 与影视模块的关系

影视站源是 Go 核心执行的 JS 模块（`runtime: "js"`，接口为分类/目录/详情/播放）；阅读模块 v1 是声明式数据包（`runtime: "reading"`），不需要执行代码。两者的手动添加交互一致：选文件或填地址、安装前确认、开关启用、卸载、同 id 覆盖。以后若要做能实时抓取合法书站的 JS 阅读源，可在同一 manifest 字段上扩展 runtime，catalog 的书/章节数据结构保持不变。
