# NearbyMapNotes

[English](README.md) · **简体中文**

一个《魔兽世界》插件：把与当前区域相邻的各区域里的 HandyNotes 与 HandyNotes: MapNotes 图标显示到世界地图上。它兼容 **Open Maps: Region Icons**：可以独立运行，装有 Region Icons 时与其协同。在 OpenMap 的拼接世界地图（stitched map）上，它把当前区域四周的相邻区域画在同一张画布上。

## 背景与署名

我在自己使用中遇到了同一个问题：装了 HandyNotes: MapNotes 之后，在 OpenMap 的拼接地图上平移或缩放时它的图标会消失。这个问题此前已由 **Axejess** 单独提交过上游报告 [issue #578](https://github.com/openmap-world/openmap/issues/578)，我是在独立发现之后才看到它的，复现结果一致。由于修复应当落在 HandyNotes 适配层而不是 Region Icons 本身，我以 **YJ2CS** 的身份编写了本插件。

NearbyMapNotes 的设计思路来自 **mager1794** 在 CurseForge 发布的 **Open Maps: Region Icons**，原插件清单署名为 **Dinoblankie + Claude**。相邻区域的判定和图标坐标换算沿用了上游 `Zones.lua` 等代码的做法，部分实现可能直接复制或改写自 Region Icons。[Region Icons 上游项目](https://www.curseforge.com/wow/addons/open-maps-region-icons)

**兼容 Region Icons。** NearbyMapNotes 自行查找相邻区域并绘制其中的 HandyNotes 图标。启用 Region Icons 时与其协同：Region Icons 继续提供它的其它图标源、小地图和大陆模式，而它自己对 HandyNotes 的那一遍扫描会关掉，避免重复绘制。

## 我补充的内容

- **用独立 provider 绘制相邻区域图标。** 插件向 HandyNotes 索取每个相邻区域的图标并自行绘制：相邻区域＝所在大陆上矩形与当前区域相接的那些区域，坐标按客户端的区域矩形换算（拼接图上走 OpenMap 的视图）。当前地图与大陆视图仍由 HandyNotes 自己绘制。
- **兼容 Region Icons。** 无论是否安装 Region Icons，相邻区域的图标都由本插件自己绘制。装有 Region Icons 时，本插件会关掉 Region Icons 自己对 HandyNotes 的那一遍扫描（以及 MapNotes 路径点 provider 的那一遍），避免重复绘制，并遵守 Region Icons 中针对本插件的开关（“其他插件的世界地图图标” / `/regionicons source NearbyMapNotes`）。
- **互不干扰的 pin 生命周期。** 独立的 pin 模板与隔离的刷新流程，使某个区域的 MapNotes 刷新不会清空当前地图的图标，也不会清掉已经画好的其他相邻区域 pin。
- **暴雪自己的图标也一并桥接（只限客户端自己画的那两类）。** 客户端只为当前底图绘制它的兴趣点（传送门、银行、游学者的学徒、旅店、军需官）和小图钉（宝箱、稀有、世界事件），城市被降级到所属区域后就全丢了。插件把玩家所在地图的这两类图标画到显示的图上：图集名与坐标都直接取自客户端（`C_AreaPoiInfo` / `C_VignetteInfo`），并跳过画布上已有的，不重复。可接任务标记也一并桥接：重要任务的蓝色感叹号用 `importantavailablequesticon`（客户端自己的可接任务 provider 画的就是这个图集），普通任务用 `QuestNormal`（黄色感叹号），数据取自该区域的任务线。主线/传说/元任务/日常的标记不重画——游戏本来就在这些位置画了，再画一份只会叠在上面。已在任务日志里的、被隐藏的、账号已完成的都交给客户端自己处理；世界任务标记同样不重画。`/nmn blizzard` 可关闭。
- **沿用 HandyNotes 的外观与交互。** 相邻区域的 pin 使用 HandyNotes 配置中的尺寸与透明度，限制缩放时的放大倍数，并把悬停与点击事件转交给原插件；创建 pin 时规避了一次受保护的鼠标穿透调用，避免战斗中报错。
- **兼容 MapNotes 的路径点。** 默认跳过 Region Icons 对 MapNotes 当前地图路径点 provider 的相邻区扫描——那一次扫描在正式服 12.1.7 上会请求已不存在的 `BlizzardWaypointPinTemplate`。本插件不会覆盖用户已显式设置过的图标源开关，并在刷新时隔离单个 HandyNotes 插件的报错。
- **两个清单都补上了正式服支持。** 上游的 `.toc` 只声明了 `## Interface: 16001`（魔兽世界：永存）。我把 Region Icons 与本插件的清单一并改成 `16001, 120100, 120105, 120107`，这样在正式服 12.x 上两者都不会被当成过期插件。我实际运行与开发用的客户端是 12.1.7（Interface `120107`）。

## Region Icons 兼容性

本插件不需要 Region Icons：相邻区域的 HandyNotes 与 MapNotes 图标由它自己绘制。装上 Region Icons 之后，会额外得到：

- **它的其它图标源**——相邻区域的 Questie、TomTom、GatherMate2 等 HereBeDragons 插件、RareScanner，以及暴雪的飞行点、副本入口与兴趣点；
- **小地图**——靠近区域边界时，邻区的图标也会出现在小地图上，而不只是世界地图；
- **大陆模式**——在大陆地图上显示所有区域的图标（默认关闭）；
- **它的开关**——`/regionicons` 与 `/regionicons sources`：按表面、按图标源各自开关，本插件也会出现在图标源列表里，任何一项都能单独关掉而不必禁用本插件。

装有 Region Icons 时，本插件仍然自己绘制相邻区域。它会关掉 Region Icons 自己对 HandyNotes 的那一遍扫描（以及 MapNotes 当前地图路径点 provider 的那一遍），避免同一图标画两次，并遵守 Region Icons 中针对本插件的开关：“其他插件的世界地图图标”或 `/regionicons source NearbyMapNotes` 会关闭本插件的图标。Region Icons 继续提供它的其它图标源、小地图与大陆模式。执行 `/nearbymapnotes` 会报告 provider 状态和上次刷新画了多少图标。

## 下载

CurseForge 项目页：<https://www.curseforge.com/wow/addons/openmap-nearbymapnotes-extension-for-handynotes>（项目 ID 1855151）。

插件从 v0.3.0 起改名为 **NearbyMapNotes**。已发布的 v0.2.0 仍使用旧名 `RegionIcons_HandyNotes`。[GitHub 下载页](https://github.com/YJ2CS/NearbyMapNotes/releases)

| 包类型 | v0.2.0 文件名 | 改名后的命名格式 |
| --- | --- | --- |
| 单插件包 | `RegionIcons_HandyNotes-0.2.0.zip` | `NearbyMapNotes-<版本号>.zip` |
| 含 Region Icons 的组合包 | `OpenMaps_RegionIcons_HandyNotes-0.2.0.zip` | `OpenMaps_NearbyMapNotes-<版本号>.zip` |

想独立使用，或已经装了 Region Icons，选单插件包即可。组合包另含上游插件 `RegionIcons/`。[许可说明](#许可)

从 v0.1.0 或 v0.2.0 升级时，先禁用或移除旧的 `RegionIcons_HandyNotes/`，再启用 `NearbyMapNotes/`，以免重复绘制图标。

## 安装

1. 安装 [HandyNotes](https://www.curseforge.com/wow/addons/handynotes)；如需 MapNotes 的地图图标，再装 [HandyNotes: MapNotes](https://www.curseforge.com/wow/addons/mapnotes)。[Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons) 是兼容的——想要它的其它图标源（Questie、TomTom、稀有怪、暴雪的兴趣点）再装。
2. 把 `NearbyMapNotes` 文件夹放进客户端的 `Interface/AddOns` 目录并启用。使用拼接地图请安装 [OpenMap](https://github.com/openmap-world/openmap)。
3. 打开任意区域地图，执行 `/nearbymapnotes`：它会报告 provider 状态和上次刷新画了多少图标。

## 许可

保留所有权利 —— 见 [LICENSE](LICENSE)。本插件可以安装并在游戏内使用；复制、修改或再分发需要版权所有者的书面许可。Open Maps: Region Icons 不在本仓库内，仍按其自身许可发布。
