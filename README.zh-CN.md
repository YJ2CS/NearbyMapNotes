# RegionIcons_HandyNotes

[English](README.md) · **简体中文**

一个《魔兽世界》伴生插件：通过 Region Icons，把相邻区域的 HandyNotes 与 HandyNotes: MapNotes 图标显示到世界地图上。启用 Region Icons 的 OpenMap 与插件图标源后，同样适用于 OpenMap 的拼接世界地图（stitched map）。

## 背景与署名

我在自己使用中遇到了同一个问题：装了 HandyNotes: MapNotes 之后，在 OpenMap 的拼接地图上平移或缩放时它的图标会消失。这个问题此前已由 **Axejess** 单独提交过上游报告 [issue #578](https://github.com/openmap-world/openmap/issues/578)，我是在独立发现之后才看到它的，复现结果一致。由于修复应当落在 HandyNotes 适配层而不是 Region Icons 本身，我以 **YJ2CS** 的身份编写了这个伴生插件。

本项目基于 **mager1794** 在 CurseForge 发布的 **Open Maps: Region Icons**（插件清单中署名为 **Dinoblankie + Claude**）。相邻区域的识别与图标定位由 Region Icons 提供，本插件只补上 HandyNotes 与 MapNotes 的适配层，并把 Region Icons 作为独立安装的依赖。[Region Icons 上游项目](https://www.curseforge.com/wow/addons/open-maps-region-icons)

## 我补充的内容

- **用独立 provider 绘制相邻区域图标。** 伴生插件向 HandyNotes 索取每个相邻区域的图标，再把定位交给 Region Icons；当前地图与大陆视图仍由 HandyNotes 自己绘制。
- **互不干扰的 pin 生命周期。** 独立的 pin 模板与隔离的刷新流程，使某个区域的 MapNotes 刷新不会清空当前地图的图标，也不会清掉已经画好的其他相邻区域 pin。
- **沿用 HandyNotes 的外观与交互。** 相邻区域的 pin 使用 HandyNotes 配置中的尺寸与透明度，限制缩放时的放大倍数，并把悬停与点击事件转交给原插件；创建 pin 时规避了一次受保护的鼠标穿透调用，避免战斗中报错。
- **兼容 MapNotes 的路径点。** 默认跳过 Region Icons 对 MapNotes 当前地图路径点 provider 的相邻区扫描——那一次扫描在正式服 12.1.7 上会请求已不存在的 `BlizzardWaypointPinTemplate`。伴生插件不会覆盖用户已显式设置过的图标源开关，并在刷新时隔离单个 HandyNotes 插件的报错。
- **两个清单都补上了正式服支持。** 上游的 `.toc` 只声明了 `## Interface: 16001`（魔兽世界：永存）。我把 Region Icons 与伴生插件的清单一并改成 `16001, 120100, 120105, 120107`，这样在正式服 12.x 上两者都不会被当成过期插件。我实际运行与开发用的客户端是 12.1.7（Interface `120107`）。

## 下载

发布的压缩包同时包含 `RegionIcons/` 与 `RegionIcons_HandyNotes/` 两个文件夹：解压到 `Interface/AddOns` 即可使用。`RegionIcons/` 是原作者的作品，许可说明见[下文](#许可)。如果你更愿意从 CurseForge 安装 Region Icons，只取 `RegionIcons_HandyNotes/` 也可以，它不需要其它改动。

## 安装

1. 为你的客户端安装 [Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons) 与 [HandyNotes](https://www.curseforge.com/wow/addons/handynotes)；如需 MapNotes 的地图图标，再安装 [HandyNotes: MapNotes](https://www.curseforge.com/wow/addons/mapnotes)。
2. 把 `RegionIcons_HandyNotes` 文件夹放进客户端的 `Interface/AddOns` 目录并启用。如果使用拼接地图，请安装 [OpenMap](https://github.com/openmap-world/openmap)，并在 Region Icons 中启用 OpenMap 与插件图标源。
3. 打开任意区域地图，执行 `/riconshn` 查看本插件 provider 的状态与上一次相邻区域绘制的图标数；执行 `/regionicons sources` 查看 Region Icons 的图标源开关。

## 许可

保留所有权利 —— 见 [LICENSE](LICENSE)。本插件可以安装并在游戏内使用；复制、修改或再分发需要版权所有者的书面许可。Open Maps: Region Icons 不在本仓库内，仍按其自身许可发布。
