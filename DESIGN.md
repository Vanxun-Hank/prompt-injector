---
name: Prompt Injector
description: 原生深色内容工作台与快捷浮窗，保留经验、来源和 Prompt 的可读性。
colors:
  text: "#F4F4F2"
  secondary: "#A8A8A4"
  tertiary: "#92928F"
  focus: "rgb(76% 76% 76%)"
  error: "#FFAA9D"
  canvas: "#0B0B0B"
  shell: "#101010"
  panel: "#151515"
  band: "#1D1D1D"
  selection: "#292929"
  segment-indicator: "#383838"
  border: "#2B2B2B"
  shell-outline: "#3C3C3C"
  shell-outline-contrast: "#727272"
  editor-outline: "#626262"
  requirements: "#F5D975"
  coding: "#99A8FF"
  debugging: "#FFAA85"
  review: "#C5A0FF"
  release: "#F699C8"
  category-mint: "#74D5A8"
  category-cyan: "#71CDD9"
  category-lime: "#BEDA7B"
  category-ochre: "#D8B279"
  category-sky: "#79B7EE"
  category-rose: "#D999AF"
  category-sage: "#9EBBA6"
  category-taupe: "#B9A58F"
  category-olive: "#CED1A3"
  category-slate: "#AAAFCB"
typography:
  headline:
    fontFamily: system-ui
    fontSize: 26px
    fontWeight: 500
  preview-title:
    fontFamily: system-ui
    fontSize: 22px
    fontWeight: 500
  launcher-title:
    fontFamily: system-ui
    fontSize: 18px
    fontWeight: 500
    lineHeight: 26px
  row:
    fontFamily: system-ui
    fontSize: 14px
    fontWeight: 500
  management-card-title:
    fontFamily: system-ui
    fontSize: 17px
    fontWeight: 500
  body:
    fontFamily: system-ui
    fontSize: 13px
    fontWeight: 400
    lineHeight: 22px
  launcher-reading:
    fontFamily: system-ui
    fontSize: 14px
    fontWeight: 400
    lineHeight: 24px
  reading:
    fontFamily: system-ui
    fontSize: 15px
    fontWeight: 400
    lineHeight: 28px
  discussion-reply:
    fontFamily: system-ui
    fontSize: 16px
    fontWeight: 400
    lineHeight: 28px
  preview-reading:
    fontFamily: system-ui
    fontSize: 16px
    fontWeight: 400
    lineHeight: 32px
  preview-explanation:
    fontFamily: system-ui
    fontSize: 14px
    fontWeight: 400
    lineHeight: 28px
  label:
    fontFamily: system-ui
    fontSize: 12px
    fontWeight: 400
  caption:
    fontFamily: system-ui
    fontSize: 11px
    fontWeight: 400
  statistic:
    fontFamily: system-ui
    fontSize: 34px
    fontWeight: 600
  code:
    fontFamily: ui-monospace
    fontSize: 13px
    fontWeight: 400
    lineHeight: 22px
rounded:
  shell: 24px
  management: 20px
  panel: 16px
  document: 12px
  button: 10px
  field: 9px
  row: 10px
  segment: 7px
  checkbox: 4px
spacing:
  tight: 4px
  small: 8px
  control: 12px
  section: 16px
  panel-gap: 20px
  content-edge: 24px
  main-edge: 32px
components:
  action-outline:
    backgroundColor: transparent
    textColor: "{colors.text}"
    rounded: "{rounded.button}"
    size: 40px
  action-primary:
    backgroundColor: "{colors.selection}"
    textColor: "{colors.text}"
    rounded: "{rounded.button}"
    height: 40px
  category-row:
    textColor: "{colors.text}"
    typography: "{typography.row}"
    rounded: "{rounded.row}"
    height: 44px
  entry-row:
    textColor: "{colors.text}"
    typography: "{typography.row}"
    rounded: "{rounded.row}"
    height: 64px
  entry-row-compact:
    height: 76px
  management-row:
    textColor: "{colors.text}"
    typography: "{typography.row}"
    rounded: "{rounded.row}"
    height: 80px
  management-summary-card:
    backgroundColor: "{colors.shell}"
    textColor: "{colors.text}"
    typography: "{typography.management-card-title}"
    rounded: 14px
    height: 178px
  management-reading-panel:
    backgroundColor: "{colors.shell}"
    textColor: "{colors.text}"
    typography: "{typography.preview-reading}"
    rounded: "{rounded.panel}"
    padding: "24px 32px"
  management-reading-panel-compact:
    padding: "{spacing.content-edge}"
  segment-group:
    backgroundColor: "{colors.band}"
    textColor: "{colors.secondary}"
    rounded: "{rounded.button}"
    padding: "{spacing.tight}"
  segment-selected:
    backgroundColor: "{colors.segment-indicator}"
    textColor: "{colors.text}"
    rounded: "{rounded.segment}"
  panel:
    backgroundColor: "{colors.panel}"
    textColor: "{colors.text}"
    rounded: "{rounded.panel}"
    padding: "{spacing.content-edge}"
  detail-document:
    backgroundColor: "{colors.panel}"
    textColor: "{colors.text}"
    rounded: "{rounded.document}"
    padding: "{spacing.section}"
  discussion-user:
    backgroundColor: "{colors.band}"
    textColor: "{colors.text}"
    typography: "{typography.reading}"
    rounded: "{rounded.document}"
    padding: "12px 16px"
  discussion-reply:
    textColor: "{colors.text}"
    typography: "{typography.discussion-reply}"
  experience-row:
    textColor: "{colors.text}"
    rounded: "{rounded.row}"
    height: 52px
  experience-workbench-row:
    textColor: "{colors.text}"
    typography: "{typography.reading}"
    rounded: "{rounded.row}"
    height: 70px
  experience-checkbox:
    rounded: "{rounded.checkbox}"
    size: 18px
  editor-field:
    backgroundColor: "{colors.shell}"
    textColor: "{colors.text}"
    rounded: "{rounded.field}"
    height: 44px
---

# Design System: Prompt Injector

## Overview

**Creative North Star: "原生深色内容工作台"**

安静的中性深黑外壳承载紧凑、清楚的内容工具。管理窗口让浏览、经验录入整理、长内容审核编辑和使用统计各有空间；快捷浮窗保持单窗三级调用。白色通用控件、灰色辅助信息与局部分类色建立层次，渐变 Logo 是贯穿两个窗口的识别资产。

本规范合并既有原生约定、Figma 移植与之后确认的界面精简；用户最新修订优先。系统字体、可选择正文、原生焦点和键盘行为继续服务于快速查找与调用；彩色柔光集中在 Logo、管理分类色点和浮窗分类文字。界面组成来自 [管理窗口 brief](docs/content-manager-brief.md)、[内容阅读 V2](docs/content-reading-v2.md)、[内容管理 V6](docs/content-management-v6.md) 与 [浮窗更新 brief](docs/launcher-refresh-brief.md)，授权和原型审核状态只在 [prototype.md](docs/prototype.md) 维护。

**图例来源**　审查版基于 `9a1df56`，以下图例来自构建 `20261212T040804Z` 的原生视觉验证。黄色编号仅用于说明。历史图例来自 `20261126T181551Z`，不再作为新组件的默认样式。

**历史依据（2026-11-25）**为 V7 连续工作台及管理窗口修复的源码，以及隔离构建 `20261118T015040Z` 的原生截图。对照范围含浮窗三级、内容库常用与最小尺寸、原位编辑、分类弹层、AI 建议比较、手动录入、整理工作台和使用统计。截图及系统验收边界见 [测试记录](docs/testing.md#2026-11-18--管理窗口与全屏关闭)。

**V5 历史依据（2026-11-03）：**当时提取会话、审核和十五色循环的原生画面对照为 `artifacts/tests/20261102T161703.310103Z/ui/experience-chat.png`、`experience-minimum.png`、`experience-review.png`、`experience-original.png`；它们是两条经验 fixture，与 V5 Figma 的二十条示例分开记录。V5 默认／最小双栏参考为 `artifacts/conversation-v5/multi.png` 与 `minimum.png`，聊天布局已由 V6 替代。此前 V2 浏览、原文、说明及分类滚动依据 `artifacts/tests/20261101T044433.502881Z/ui/`；既有编辑与统计规范继续保留。历史真实 API 与系统验收边界见 [testing.md](docs/testing.md) 和 [实现记录](docs/experience-dialogue.md)。

**历史证据（2026-10-30）：**初版规范依据当日的 `Theme.swift`、`DesignUI.swift`、管理／编辑／统计／浮窗视图及本地 Design 资源提取。该轮对齐与图标修正的完整套件通过：52 项 Swift、7 项 Python 与 108 项原生检查，并留存 19 张新截图，报告为 `artifacts/tests/20261030T162746.795484Z/summary.json` 与 `ui/report.json`，构建 ID 为 `20261030T162750Z`，源码指纹为 `ffbe2067cbe2fae4e26a2103420947320e65bf8bba802c0090d440294c140bba`。独立视觉复核 SHIP，检查 `.impeccable/review/alignment/` 的全部 19 张有效截图；结论覆盖各尺寸浮窗、侧栏、编辑与统计的文字对齐，以及图标资源和打包结果。原生检查验证运行时与打包图标的透明外画布，源 PNG、10 张构建 PNG 与 ICNS 的 alpha 检查留在 `artifacts/alignment/icon-alpha.log`；八张打包位图均有来源记录。此前正常应用已通过系统绿色按钮进入独立 Space 全屏；该轮已重启至上述构建并打开现有内容库。Dock 的实际系统外观未取得截图，真实跨应用输入框插入也未在该轮版本复验，不将这些边界算作该轮视觉通过。最新进度见 [移植记录](docs/figma-integration.md)。前置 token 的 CSS px 在 AppKit 中对应同数值的逻辑 pt；侧车 HTML/CSS 仅供设计面板预览，不模拟 AppKit 的排版、焦点环或系统阴影；侧车八级 OKLCH 梯度是合成展示色，不是原生颜色 token。

**Key Characteristics:**

- 中性深黑底、炭灰面板与低对比细边界。
- 白色通用控件；分类语义色按具体界面使用。
- 渐变 Logo、管理分类柔光色点与浮窗分类文字柔光。
- 系统比例字体、可选择正文、原生键盘与辅助功能行为。

## 设计语言与图例

深色表面用明度区分层级，留白和字号决定阅读顺序。白色用于通用操作，灰色承载次要信息。分类色帮助识别内容归属，在统计里延续同一分类顺序。柔光只用于品牌和指定的分类标识。错误用文字说明原因，颜色仅作补充。

| 任务 | 复用起点 | 判断方法 |
| --- | --- | --- |
| 改页面结构 | [管理窗口](macOS/PromptInjector/Features/ManagementWindow.swift) 或 [快捷浮窗](macOS/PromptInjector/Features/LauncherView.swift) | 需要长时间阅读和编辑时用管理窗口。要回到原输入框时用浮窗。 |
| 改控件 | [Theme.swift](macOS/PromptInjector/Features/Theme.swift) 与 [DesignUI.swift](macOS/PromptInjector/Features/DesignUI.swift) | 用 `ActionButton` 执行动作，用 `ChoiceSegments` 切换同一对象的视图。需要独立边界的内容区使用 `SurfaceView`。 |
| 改状态 | 下方组件说明与原生实现 | 悬停表示指向，按下表示控件正被按住，选中在移开后保留。键盘焦点单独可辨，成功反馈以实际结果为准。 |

[内容库与搜索](#内容库与搜索) · [整理工作台](#整理工作台) · [浮窗详情](#浮窗详情)

## 模块与组件选用

**每次新增或修改 UI 前，先查阅本文件。** 按下表找到最接近的页面，核对[设计语言与图例](#设计语言与图例)、布局、色彩和控件。用户确认的设计变更须同步更新本文件及受影响的图例，具体见[维护与变更](#维护与变更)。设计原型与用户确认记录见 [prototype.md](docs/prototype.md)。页面标题、正文和主操作沿用原壳的对齐线，先用间距和文字层级表达分组。

| 任务 | 参考与复用 | 交互规则 |
| --- | --- | --- |
| 快速定位并调用 | `LauncherView`、`DetailDocument`、`ActionButton` | 分类、概要、详情共用一窗。页头和操作区固定，正文滚动，返回保留上一级位置。 |
| 浏览多条内容 | `ManagementGrid`、`ManagementCard`、`SidebarItem`、`SearchBox` | 先展示概要，点卡片或按 Return 看详情。来源单独可点。栏宽变小时改列数。 |
| 阅读一条或原位编辑 | `ManagementLibraryView`、`PromptEditorView`、`TextDocument`、`ChoiceSegments` | 列表和详情各自滚动，页签切换同一条的不同正文，返回保留搜索与选择。 |
| 阅读每周精选 | `WeeklyPicksView`、`WeeklyPickCardView` | 当页展示摘要、「可以试试」和原帖入口。单篇限宽居中，双篇并排，三篇才显示横向导航。 |
| 连续录入与逐条处理 | `ExperienceView`、`ExperienceRowCell`、`PromptEditorView(workbenchMode: true)` | 左侧选择上下文，右侧浏览或编辑。当前查看、批量勾选、确认保存是独立状态。 |
| 就地短选择、比较或确认 | `CategoryPopover`、`PromptComparisonView`、现有 `NSAlert` | 短选择锚在触发字段，比较保留左右上下文，永久删除点名目标并默认取消。 |
| 查看一段时间的数据 | `UsageDashboard`、`ChoiceSegments`、`SurfaceView` | 时段控制在页头，趋势、排名、分布分区。数据为零按实际状态呈现。 |

通用容器与导航维持深灰、细边界和白色操作。分类色和柔光用于已定义的分类、统计和品牌位置。尺寸沿用上方 token 与对应原生组件。需要新的布局结构、控件变体或界面文案时，先说明场景并确认。

验收时用正常与最小窗口核对首行、栏宽、边距、长标题和滚动。经过键盘的路径核对焦点与 Escape／返回。数据页按实际流程核对加载、空结果、失败和恢复。原生窗口用 `python3 scripts/test-suite.py --tier desktop`，需要视觉对照时用 `--tier visual`。运行与证据约定见 [testing.md](docs/testing.md)。

### 维护与变更

- 新页面先在上表选一个最接近的任务，沿用窗口结构、对齐线和现有组件。仅出现新的使用条件时，说明旧组件的限制与适用范围，确认后再增加变体。
- 共用数值只在文件顶部的设计变量中定义。正文解释在什么场景选用，特例写在对应组件旁。旧版图例保留版本标签，不能作为新页面的默认样式。
- 确认设计变更后，在本次改动中同步更新对应条文，记录适用页面、组件、状态和例外。外观变化时同步更新截图和组件标注。截图只用隔离样例，标明构建与核对范围。
- 合并前比较常用与最小窗口、长内容和相关输入状态，检查同组件的其他使用处。设计授权与未决提案沿用 [原型记录](docs/prototype.md)，测试证据沿用 [测试记录](docs/testing.md)。

## Colors

中性层次组织界面，分类色负责识别和统计数据，不替代通用操作的白色文字与图标。

### Primary

- **通用操作白**（`text`）：导航、按钮、选中页签和时段文字；主要按钮使用 `selection` 深灰底，不使用旧版亮色实心插入样式。
- **中性焦点**（`focus`）：延续原生焦点语义，不作为分类或品牌色。
- **失败反馈**（`error`）：保存、复制或插入失败时使用，不作为常态装饰。
- **渐变 Logo**：运行时优先加载 [Logo.png](macOS/PromptInjector/Resources/Design/Logo.png) 的 3 倍透明导出以保留柔光，[Logo.svg](macOS/PromptInjector/Resources/Design/Logo.svg) 留作原始矢量源。保持批准稿的轮廓、五色渐变与同形柔光，不以近似渐变或系统图标重画；渐变停止点由资源文件持有，不再另建一份色值表。

### Secondary

- **需求暖黄**（`requirements`）、**编码淡蓝**（`coding`）、**排查珊瑚**（`debugging`）、**审查淡紫**（`review`）、**发布粉色**（`release`）：保留原五色及其顺序，名称仅保留初始种子的历史含义，不按分类 ID 固定。
- 第六至十五色依次为 **薄荷绿**（`category-mint`）、**浅青**（`category-cyan`）、**嫩黄绿**（`category-lime`）、**柔赭**（`category-ochre`）、**天蓝**（`category-sky`）、**灰玫瑰**（`category-rose`）、**鼠尾草绿**（`category-sage`）、**灰褐**（`category-taupe`）、**浅橄榄**（`category-olive`）、**灰蓝紫**（`category-slate`）。与原五色组成十五色循环，第十六类回到第一色；分类名称来自 SQLite，不因扩色新增分类或设置项。
- 管理窗口的侧栏分类名及预览分类名使用对应彩色文字；预览只显示分类名称，条目列表不再重复分类元信息。侧栏、编辑选择器、趋势图图例和分类分布保留对应柔光色点。编辑选择器文字、趋势图图例和分布名称保持中性；统计曲线、面积与占比条使用分类色。
- 浮窗不出现分类色点；第一层分类名及后续页顶部当前分类名使用对应彩色文字和柔光。条目标题、简述、数量及操作仍是中性色。

### Neutral

- `canvas`、`shell`、`panel`、`band`、`selection`：从主背景、侧栏／浮窗外壳、内容面、横向操作条到选中状态逐层提亮。
- `secondary`、`tertiary`：简述、说明、数量、来源与快捷键提示；辅助数量保持灰色。
- `border`：面板、输入框、细分隔线与轮廓按钮边界；`editor-outline` 用于长内容编辑面板。浮窗外边线使用 `shell-outline`，提高对比度时改用 `shell-outline-contrast`。

**The Neutral Controls Rule.** 通用导航、按钮、选中页签与时段使用深灰底和白色文字／图标；分类色只进入上述明确的分类与数据位置。

**分类光点对齐。** 以 7 pt 亮芯与实际文字字形的垂直中心为准，忽略 27 pt 柔光外延。卡片和分类弹层使用 `CategoryDot.place` 与 `Theme.placeLine`；自绘行沿用同一中线。截图按显示倍率还原为 pt 后，亮芯与文字中心偏差不超过 1 pt。修改后运行 `swift test --filter CategoryAlignmentTests`。

**The Shared Category Order Rule.** 侧栏、编辑器、预览、浮窗和统计均按 SQLite 的完整分类顺序取循环色，不按当前筛选结果重新编号；名称始终保留，颜色不作为唯一标识。

## Typography

**Display / Body Font:** `NSFont.systemFont`。**Code Font:** `NSFont.monospacedSystemFont`，仅浮窗 Prompt 的围栏代码段使用。

客户端使用系统字体是有意选择。Figma 中 Inter 与 Noto Sans SC 是解决预览导出缺字的表达方式，不要求在客户端嵌入这些字体。普通中文、英文说明和 Prompt 段落继续使用比例字体。

- `headline` 用于管理页与统计页标题；`preview-title` 用于管理预览标题；`launcher-title` 用于浮窗详情标题。
- `row` 用于条目标题与浮窗分类；管理预览分类为 13 pt 中等字重，管理侧栏名称为 13 pt 常规字重。品牌标题为 15 pt 半粗体，局部区块标题为 16 pt 中等字重。
- `body` 用于小窗正文，默认尺寸使用 `launcher-reading`；`reading` 用于编辑器长文本，均保持比例字体。`discussion-reply` 保留为历史 token，V6 不再展示聊天回复。管理简述编辑使用 13 pt／24 pt 行高。
- `preview-reading` 用于管理预览的 Prompt 与作者原文；`preview-explanation` 仅用于独立的整理说明页。原文页的来源为 13 pt／24 pt 行高，HTTP／HTTPS 链接保留原生点击能力。
- `label`、`caption` 和 `statistic` 分别用于辅助标签、弱提示和统计大数值。字段标签可用中等字重，不将全部辅助信息加粗。

需要居中的标签与列表文字由 `Theme.placeLine` 结合 CoreText 可见字形边界及原生 `firstBaselineOffsetFromTop` 放置，兼容翻转和非翻转容器；不用控件框高度推测可见文字中心。搜索、标题和来源等单行可编辑字段使用稳定的字体基线，输入字符变化时不跳动。侧栏与统计图例、分布文字由 `Theme.drawLine` 按可见字形居中绘制；统计排行的 `UsageTableCell` 在每次布局时居中标签。

浮窗详情标题最多两行；正文按字符换行并在内部滚动。Prompt 围栏在浮窗显示时转为代码样式，复制仍读取完整原始字段，保留围栏和换行。

## Layout

管理窗口与浮窗共用色彩、组件和间距语言，保留各自的原生窗口与滚动结构。

### Management

目标初始尺寸 1440 × 960 pt，最小 1100 × 720 pt，启动时按可用屏幕范围收敛。侧栏固定 216 pt，主区从 x = 248 pt 开始，右侧留 32 pt。侧栏主导航与分类由分隔线分组，分类整行高 44 pt、相邻行起点相隔 49 pt，净间距 5 pt。分类区域独立滚动，主导航和底部快捷键固定。窗口保留系统红黄绿按钮及独立 Space 原生全屏。全屏关闭、草稿保存和 Dock 重开见 [窗口行为](docs/architecture.md#当前边界)。

内容库页头左侧显示标题和数量，右侧依次为搜索、卡片／列表和「新增经验」。内容区从 y = 134 pt 开始，底部留 32 pt。默认用摘要网格，阅读和原位编辑使用列表与详情双栏，间隔 20 pt。列表宽度取主区的 30%，四舍五入后限制在 280–352 pt，避免 1380 pt 窗宽附近突然跳动。预览默认打开 Prompt，页签「Prompt / 作者原文 / 整理说明」各有正文。阅读正文最大宽度 640 pt，切换条目回到 Prompt 顶部。同一条目的各分段独立记住阅读位置，正文变短或视口增高时限制在可滚动范围内。浮窗详情遵循同一原则。底部保留复制、编辑、删除，复制始终取完整 Prompt。

经验录入与整理页主体同样从 y = 134 pt 开始。原文／链接与手动填写共用录入卡片，手动模式在卡内并排放原文和 Prompt，来源在下。进入工作台后，左列用主区 30% 宽度、最多 300 pt，右侧放编辑内容或追加录入。保留底部返回、生成、确认和状态位置，保存已确认条目在页头。工作台在 720–960 pt 窗高间连续调整。最矮时主区从 y = 110 pt 开始，表单再收回 36 pt，原文收起且没有校验错误时 Prompt 区高 218 pt。原文展开和错误提示优先保持可读。

兼容保留的独立编辑布局使用 64 pt 顶部操作条。日常已有条目编辑采用下方 V7 原位编辑规范。

统计页在主区整体纵向滚动。图例每多一行增加 26 pt，排行与分类分布随之下移，分布面板按分类数量增高。页头左侧是标题与日期，时段分段位于右上 y = 32 pt；四个指标从 y = 112 pt 开始，趋势图从 y = 260 pt 开始，单行图例时排行和分类分布从 y = 580 pt 开始。指标间隔 16 pt，主要面板间隔 20 pt。指标辅助值只保留实际日均与百分比等数字，不显示解释条或常态页脚。统计内容使用本地成功动作记录，零记录显示真实空状态。主滚动区关闭自动内容 inset，保持与其他管理页面相同的顶部位置；排行行高 38 pt，单元格间距为零，标题列与数值列跟随各自表头对齐。

### Launcher

单窗三级导航，初始 620 × 520 pt，最小 360 × 300 pt。固定顶部和底部，中间滚动；窗口宽度小于 450 pt 时左右留白从 24 pt 收到 16 pt，条目行高从 64 pt 增为 76 pt，分类和条目页把数量并入页头，简述允许两行。`PromptCell` 的紧凑状态直接由窗口宽度传入，不以原生表格给出的单元格高度判断。分类行高 44 pt，浮窗列表行间距 8 pt。

第一层显示 Logo 和品牌名，后续页显示返回与当前分类；不显示目标应用标签。顶部高度为 56 pt，紧凑时 52 pt；底部常态为 60 pt，紧凑时 56 pt，小窗单行短错误用 64 pt，其他错误至少 104 pt，按实际行数扩展。小窗双行标题下正文上下留白 12 pt，短错误时 8 pt，其余为 16 pt。详情不重复显示顶部来源行，完整来源仍在“经验与来源”中可读。

详情在标题下提供“Prompt / 经验与来源”分段，Prompt 默认打开。正文只使用一个面板，原始经验、来源、解释之间用细线区隔；空字段隐藏，正文内部滚动。

## Elevation & Depth

内部以纯色面板、低对比细边界和状态提亮表达层次，不给每个容器加阴影。两个窗口保留 macOS 系统窗口阴影。浮窗使用 HUD／behind-window 毛玻璃和 55% 不透明度的中性 `shell` 遮罩。窗后颜色透入外壳，文字和控件保持清晰。开启「减少透明度」时使用实色，开启「增强对比度」时加强外边线。

Logo 与原五色管理分类点优先加载本地 3 倍透明 PNG，因为 AppKit 的 SVG 渲染会忽略稿件中的 blur filter；原始 SVG 保留为矢量依据，其他控件继续直接使用 SVG。Logo 原稿为同形副本透明度 0.55、Gaussian blur 标准差 3；色点原稿为 7 pt 亮芯与 27 × 27 pt 完整外延，含两层柔光（标准差 1.5／5，透明度 0.9／0.65）。这些效果由 PNG 预渲染保留，原生不再重复叠加，布局不得裁掉外缘。Logo 与原五色资源的逻辑尺寸从 PNG bitmap 像素宽高除以 3 取得，不能使用 PNG DPI 元数据推测逻辑尺寸。第六至十五色由 `DesignAssets.categoryDot` 按同样 27 pt 外延、7 pt 亮芯绘制，使用透明度 0.6、blur 7 pt 的零偏移原生阴影；不存在十五份 PNG 资源。浮窗分类文字继续由 `Theme.glow` 叠加文字阴影（透明度 0.55、blur 3 pt）与 layer 柔光（opacity 0.28、radius 9 pt），偏移均为零。

**The Scoped Glow Rule.** 柔光只强调 Logo 和明确的分类标识，不扩展到通用按钮、面板或正文。

浮窗动效沿用既有原生实现：出现从 97.5% 舒展到完整尺寸并在 0.18 秒内淡入；隐藏回收到 98.5%，在 0.12 秒内淡出。页面前进／返回分别在 0.18／0.16 秒内从左右 16 pt 移入，旧内容反向移动 10 pt 并在 0.12 秒内淡出。页面切换只作用于中间内容，材质、页头与底部静止。进入使用 `cubic-bezier(0.16, 1, 0.3, 1)`；关闭淡出使用系统 ease-in。减少动态效果时立即切换，插入交接焦点时立即隐藏。

动效不得修改保存的窗口几何；稳定显示 alpha 为 1。连续开关中断旧动效并正确反向，旧关闭回调不得隐藏新打开的窗口；导航、缩放与隐藏清理旧快照，保留选择和滚动。透明快照不接收点击或辅助功能焦点。

管理窗口的页面进入使用 0.18 秒淡化，返回内容管理使用 0.14 秒；阅读分页与当前经验切换使用 0.12 秒淡化，均为 ease-out。选择、勾选和输入即时更新；复用 `PageTransition.fade`，系统减少动态效果开启时跳过过渡，不新增开关。这是实现参数，不能代替系统设置实测或帧率验收。

## Shapes

外壳使用连续圆角，管理根视图、内部面板、详情正文、按钮和输入框依次采用前置 token 中的轮廓。面板与轮廓按钮边界为 1 pt，分隔线也为 1 pt；侧栏分类通过整行点击区和选中底色组织，不绘制重复小框。

Logo 的逻辑槽位在管理侧栏为 32 pt、浮窗为 24 pt。当前 Logo PNG 为 112 × 124 像素；32 pt 槽位中的图像框为 112/3 × 124/3 pt，x = 0、y = −5.261 pt，其他槽位按宽度同比缩放。原五色分类点 PNG 均为 81 × 81 像素，显示为 27 × 27 pt；新增十色使用同尺寸的原生绘制图像，均相对 7 pt 槽位向左／上各外扩 10 pt。菜单栏使用独立单色模板图标，36 像素资源显示为 18 逻辑 pt，由系统着色；不把彩色 Logo 当菜单栏模板。八个打包 PNG 均保留 `impeccable:prompt` 来源元数据，Figma 导出的七张另保留 `Software`；应用图标和资源说明见 [Design 资源说明](macOS/PromptInjector/Resources/Design/README.md)。

应用图标 `AppIcon.png` 保留黑色圆角底块和原有彩色品牌，只用内置 imagegen 去除底块外的白色画布；精确编辑提示保存在 PNG 元数据中。当前透明源为 1254 × 1254 像素，运行时应用图标和 ICNS 共用这张源图，打包通过系统 `sips`／`iconutil` 生成 16–1024 像素规格。界面 Logo 与菜单栏模板维持各自资源，不随应用图标改动。

装饰边界、Logo 和柔光不拦截正文选择、按钮点击或边缘缩放。

## Components

### Buttons

**图标优先。** 单一且容易辨认的动作只显示图标。数量、复合确认、权限说明和删除确认使用清楚的文字。标题、分类、来源与分段名称保留内容本身。图标随实际动作更新，悬停提示和可访问名称同步变化。

| 位置 | 用法 |
| --- | --- |
| 内容库、单条编辑 | 加号新增，左箭头返回，叉号取消，对勾保存修改。编辑、复制、插入和删除沿用各自图标。 |
| 工作台 | 加号追加，星光识别或生成，停止方块取消，带放大镜的文档查看新建议。批量保存保留数量，「确认并下一条」保留完整动作。 |
| 尺寸 | 标准按钮 40 × 40 pt，紧凑操作 36 × 36 pt，浮窗返回与关闭保留 32 pt。主操作深灰填充，普通操作透明底、1 pt 细边，图标白色。 |

悬停约 100 ms 提亮，按下立即加强底色，松开约 120 ms 恢复。禁用态不响应悬停。选中状态与键盘焦点分开。减少动态效果时立即切换。

图标来自本地 Figma SVG，未映射项才回退 SF Symbols。保留 tooltip、可访问名称和 `ActionButton` 的 AppKit exterior 焦点环。返回／关闭的点击区为 32 pt，不误套底部动作尺寸。

### Navigation

浮窗第一层只显示分类名、数量和箭头；第二层只显示标题、简述和箭头；第三层再加载正文。悬停提亮整行和箭头，选中使用 `selection`。鼠标移出原目标再松开时取消，悬停不改变当前选择。卡片来源文字与外链图标为同一点击区，与打开卡片互斥。管理侧栏导航与分类保持完整行点击区，数量弱化；列表与详情分别滚动。

**窗口入口。** 从 Finder 启动、点击 Dock 图标或点按菜单栏图标均打开或前置同一个管理窗口。最小化时还原，浮窗可见时先收起。菜单栏图标的右键与 Control 点按保留应用菜单。只有唤醒快捷键可以呼出浮窗，窗口获得焦点时不自动弹出浮窗。

全局快捷键、Return、Shift + Return、Escape、详情 `⌘Return` 的约定继续见 [launcher-brief.md](docs/launcher-brief.md)。隐藏再显示保留页面、滚动和选择。移除目标标签不改变唤起时捕获目标、插入前重新确认及失败时保留复制的行为；插入只填写，不发送。

### Segmented Views

`ChoiceSegments` 使用 `band` 底色、4 pt 内边距、4 pt 按钮间隙；选中片使用更小圆角和 `segment-indicator`，文字为白色，未选为辅助灰。管理阅读与独立编辑为 44 pt，原位编辑及工作台为 36 pt，浮窗详情为 34 pt，统计时段为 40 pt。未选片悬停仅提亮文字，保留唯一选中底色。所有分段切换使用同一块圆角底色，在 200 ms 内沿水平方向滑至新选项，标签和点击区保持固定。快速连续点选从当前显示位置转向，不排队。首次布局、尺寸变化与减少动态效果直接就位。同一项重复点击不重置内容。阅读页、原位编辑、经验录入、整理工作台、浮窗详情和统计时段共用此规则。分段使用原生按钮，选中状态提供辅助功能值。

![管理阅读分段控件的逐帧采样，包含连续点击改向](docs/images/design/20261212T040804Z/segments.gif)

### Panels and Documents

`SurfaceView` 默认是 `panel` 底、细灰边的安静容器；横向操作条使用 `band` 且不描边。管理预览与浮窗正文可选择，完整复制始终读取原始 Prompt；不从屏幕拼接被截断的文本。浮窗“经验与来源”保留独立字段与分隔线，不拆成四张重复卡片。

V6 管理列表、预览、整理和审核内容卡片局部使用 `shell`，让左右区域保持同色；Prompt 编辑区继续保留 `editor-outline`。这是内容卡片的局部使用规则，全局 `panel` 和弹层不随之改色。

### Inputs and Editor

搜索、标题与正文编辑区获得焦点时显示中性白色焦点环，失焦后保留原验证边线。分类选择的色点、文字、空白和箭头共用整框点击范围。搜索框只搜索标题与简述，高 40 pt，使用低对比深色背景、灰边、搜索图标与占位提示。标题和分类框高 44 pt。来源框按场景取值，原位编辑 36 pt，经验录入 40 pt，独立编辑 44 pt。长文本通过原生 `NSTextView` 编辑，支持撤销、白色插入光标与独立滚动。输入控件边界维持中性，编辑主面板使用较清楚的 `editor-outline`，不以分类色描边。

保存状态靠近对应操作，具体位置沿用当前页面的操作区。必填错误靠近字段，保留输入及重试入口。草稿与正式保存反馈对应各自的写入结果。分类选择与新增在字段旁同一个原生 Popover 中完成，正文保持可见。

### Experience Entry and Review

每条经验分开保留只读作者原文、来源与可编辑 Prompt。切换经验按稳定 ID 保留各条修改。重新生成时并排比较新旧内容，明确采用才替换。来源标识使用本地 `SourceX.svg`、`SourceGitHub.svg`、`SourceReddit.svg` 的 16 pt 模板图标，其他来源使用链接符号，保留来源 tooltip。旧版录入与审核过程见 [V6 实施记录](docs/content-management-v6.md)。

### V7 Summary Cards and Workbench

V7 沿用既有的颜色、字体、面板、控件与十五色顺序。

`management-summary-card` 用于内容库摘要卡片，使用 `shell`、细灰边与局部圆角；选中时只提亮边界，不增加抬升或面板柔光。标题采用 `management-card-title`、最多两行，简述最多两行，沿用 `body` 的字体与辅助灰，来源固定在卡片左下方；顶部保留分类名称和既有分类柔光点，来源操作独立于打开卡片。卡片间距采用 `section`，网格实际内容宽度至少 1000 pt 时三列，否则两列；高度与圆角由前置组件 token 定义。点按或对选中卡片按 Return 后才加载完整正文。

已有条目阅读和原位编辑复用同一列表／详情容器，保留分类、搜索、稳定 ID 和网格滚动。紧凑编辑器把标题／分类并排、简述置下，随后是阅读分段和大正文；保存／取消留在编辑区域底部，不增加独立编辑页面。

单条和多条经验共用工作台。原文可折叠，来源独立只读，Prompt 占主要编辑区域。每条生成任务独立显示原生进度指示器，取消、结束和失败后清除。`experience-workbench-row` 在标题下展示 `caption` 状态。标题沿用 `reading` 字体，当前条使用 `selection`，复选框沿用 `experience-checkbox` 和 44 pt 点击区。点文字切换查看，勾选决定批量生成集合，保存数量来自已确认条目。修改已确认内容会恢复待确认。部分保存后继续留在同一工作台，保留其余条目及各自来源。

本节依据 `ManagementGrid.swift`、`ExperienceView.swift` 与 `PromptEditor.swift`，并对照 `.impeccable/review/v7-port/` 中的 `management-library.png`、`management-grid-minimum.png`、`management-inline-editor.png` 和 `experience-organize.png`。实现与本轮既有测试报告见 [V7 原生移植记录](docs/management-v7-implementation.md)；本次文档补录没有重跑客户端、真实 API、Codex 插入、VoiceOver 或 Reduce Motion。侧车新增组件仅是静态预览，不替代原生焦点、分类柔光资源或状态逻辑。

### 每周精选

[每周精选](macOS/PromptInjector/Features/WeeklyPicksView.swift) 沿用摘要卡的底色、圆角和分类标识。标题用 22 pt，摘要与做法用 15 pt，同排按最高卡片对齐。卡间距沿用 `section`。仅原帖入口打开外链。横向切换用 280 ms，减少动态效果时立即到位。

### Feedback

连续处理沿用 V7 双栏：左栏标题旁放添加经验的纯加号按钮，新增在右栏复用原文／链接和手动表单，左栏仍可切回现有条目。当前草稿的中性垃圾桶与生成操作同行，列表右键提供同一动作；仅保护手改内容时确认。零条时去掉列表和编辑空面板，只显示状态及「继续添加／查看内容库」。

管理详情复制、编辑、删除均采用既有 40 × 40 pt 描边图标按钮，保留 tooltip、辅助功能名称和焦点；复制成功原位短暂换勾。正式删除仍使用默认取消的中性确认框。

常态界面保留内容、字段、数量、操作名称和快捷键；品牌副标题、重复筛选名称、本地保存／可调用说明、示例来源说明与静态页脚不占用页面空间。空状态、失败原因、保存／草稿状态、操作 tooltip 和快捷键提示继续保留；移除说明文字不删除原始经验、来源、解释或 Prompt 数据。

管理和浮窗的完整复制仅在写入成功后原位显示 1.2 秒对勾，重复复制重新计时，换条目清除。保留插入失败原因和权限按钮，复制结果单独播报。其他浮窗成功提示显示 2 秒，常规错误显示 8 秒；需要用户处理的插入错误持续显示并保留复制，缺权限时提供权限入口。目标、权限或写入校验失败以明确的错误类型锁住插入，按钮与 `⌘Return` 共用同一门禁；仅在重新唤起并捕获到有效新目标后解除，同时清除旧错误反馈。剪贴板写入失败或仍按住快捷键属于可重试错误，不锁住新一次尝试。错误可换行并扩展底部高度，避免遮挡动作；反馈同步发出辅助功能公告。统计记录失败与已完成的复制／插入区分呈现，不用失败统计撤销已完成动作的事实。

## Do's and Don'ts

### Do:

- **Do** 使用系统字体、原生红黄绿按钮与独立 Space 全屏、应用 Logo、文字选择和明确的可访问名称。
- **Do** 让通用控件保持中性白／深灰，所有界面按同一完整分类顺序循环十五色，保留前五色。
- **Do** 让管理预览只显示对齐的分类名称，在侧栏、编辑器和统计中保留分类色点；浮窗只使用分类文字柔光。
- **Do** 复用本地资源：Logo／原五色色点使用 3 倍 PNG 保留柔光和正确逻辑尺寸，新增十色使用同尺寸原生色点，SVG 保留为矢量来源。
- **Do** 尊重降低透明度、提高对比度与减少动态效果设置。
- **Do** 为长内容保留滚动、完整复制及保存失败后的编辑内容。

### Don't:

- **Don't** 重新采用已否决的浅色稿、旧版暖灰配方或亮色实心插入按钮。
- **Don't** 给管理预览加回分类色点，或给浮窗加分类色点和目标应用标签。
- **Don't** 添加重复的来源标题、筛选名称或无助于当前操作的常态说明。
- **Don't** 把通用按钮、编辑边界和所有统计标签染成分类色。
- **Don't** 把详情拆成四张重复卡片，或把普通正文全部改成等宽。
- **Don't** 用 Figma、HTML/CSS 预览或源码参数代替真实画面对照与原生验收。
- **Don't** 绕过插入失败门禁，或用界面成功状态代替保存成功与真实输入框写入确认。

## 组件标注图

以下三图使用原生审查构建 `20261212T040804Z` 的隔离数据。黄色编号对应图中的组件说明，不属于应用界面。

### 内容库与搜索

![内容库组件标注。1 侧栏，2 搜索与视图切换，3 新增经验，4 摘要卡片，5 来源标识。](docs/images/design/20261212T040804Z/library.png)

[管理窗口](macOS/PromptInjector/Features/ManagementWindow.swift)中的 `SidebarItem` 决定页面和分类，`SearchBox` 缩小结果范围。用[摘要卡片](macOS/PromptInjector/Features/ManagementGrid.swift)浏览条目时，打开条目和访问[来源](macOS/PromptInjector/Features/ExperienceView.swift)是两个独立动作。

![内容库分类光点与文字对齐前后对照](docs/images/design/20261212T040804Z/alignment.png)

### 整理工作台

![整理工作台组件标注。1 当前条目，2 批量勾选，3 追加经验，4 已确认数量，5 单条操作。](docs/images/design/20261212T040804Z/workbench.png)

[工作台](macOS/PromptInjector/Features/ExperienceView.swift)中，第一条的行底表示[右侧编辑区](macOS/PromptInjector/Features/PromptEditor.swift)正在展示它。第二条的勾表示它将参与批量生成。页头显示已确认 0 条，因为查看和勾选均不代表确认。

### 浮窗详情

![浮窗详情组件标注。1 返回与当前位置，2 双段切换，3 只读文档，4 固定复制与插入操作。](docs/images/design/20261212T040804Z/launcher.png)

[浮窗](macOS/PromptInjector/Features/LauncherView.swift)用 `ChoiceSegments` 切换同一条目的不同字段。长内容在[只读文档](macOS/PromptInjector/Features/DetailDocument.swift)内滚动，返回、复制与插入保持可达。

### 历史图例

构建 `20261126T181551Z` 的[内容库](docs/images/design/library.png)、[整理工作台](docs/images/design/workbench.png)和[浮窗详情](docs/images/design/launcher.png)仅供对照。新页面按本节上方的组件标注实现。

## Companion · 伴侣窗口

- 麦克风位于发送箭头左侧。录音和转写时输入区收至 56 pt，左侧叉号取消，中间显示实时音量波形或进度，右侧箭头确认转写。等待时禁用箭头。转写完恢复原输入区并将插入点置于文字末尾。

- 沿用深色材质、系统字体及圆角。伴侣窗口不显示 Logo、常驻标题或管理入口。管理侧栏保留「历史对话」和「个人记忆」。点击旧会话，加载成功后才唤起小窗。
- 鼠标进入窗口时浮现关闭、新建按钮，移出时隐藏。对话状态左关闭右新建，顶部 40 pt 覆盖正文，阅读位置不动。紧凑栏按钮位于右上，输入区域避开两枚按钮。VoiceOver 开启时保持控件可达。
- 对话输入区距左右和下沿各 16 pt，单行高 90 pt，底部保留 32 pt 圆形发送或停止按钮。空白时弱化底色，输入后用白底黑色上箭头。保留中文组字期间的占位与按键保护。
- 正文左右 16 pt，正文 14 pt、行高 23 pt。列表用悬挂缩进，表格用细横线分隔，列宽不足时可横向查看。复制回答保留原始 Markdown。
- 离开底部时在输入区上方显示 34 pt 圆形向下按钮。点击后约 0.32 秒减速滚至当前末尾。滚动期间手动操作优先，减少动态效果时直接定位。对照证据见[录屏复核](docs/companion-classic-review.md)。
