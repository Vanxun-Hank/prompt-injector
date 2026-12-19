# Bug 与回归记录

## Companion 转写等待 · 0.8.1

0.8.0 的 voice-transcribe 到 voice-complete 在本机三次约为 7、6、8 秒。9.5 秒合成样本的凭证申请、上传和下载约 4.98 秒，另有异步提交与轮询。0.8.1 把分帧传输和识别移入录音期，保留确认后一次性回填。回归入口为 QwenStreamingTests、CompanionVoiceTests 及 [V37–V39](companion-verification.md)。网络抖动时可能超过 1 秒。

## Companion 的流式尾段与排版 · 2026-12-19

- V31。此前写库和界面刷新共用 60 ms 门槛。一次到达的 40 字在一帧出现，短时间连到两段后若服务停顿，尾段必须等下次回调才显示。用可控流复现 5 条失败断言，再加入独立尾段提交与分帧显示。入口见 testShortBurstAndMixedStreamAreDisplayedProgressively、testLastDeltaDoesNotWaitForAnotherNetworkPacket、testSwitchDiscardsQueuedFramesAndRestoresCompleteAnswer、testStopDuringBufferedDisplayLeavesNoLateFrames。
- V29、V30。最小尺寸的输入区高度上限导致三行草稿被截断，中文紧贴 Markdown 强调标记时会直接显示星号。用 testMinimumWindowFitsThreeDraftLinesAboveControls 和 testStrongPunctuationTouchingCJKAndOpenMarker 覆盖。表格与代码围栏保留增量和终态两种渲染检查。
- V32。管理页隐藏视图未获得尺寸时，对空矩形直接缩进会产生无限坐标。先检查可用尺寸再排版，CompanionManagementTests 复核后无对应警告。管理侧栏的系统符号使用深色背景下可见的前景色。

## V27 · 拼音与聊天占位文字重叠 · 2026-12-19

用户截图显示首个拼音字母与「输入消息」叠在一起。核对预览构建 20261219T042437Z 与直连构建 20261219T043050Z，两者均使用同一输入控件。正常组字不会发出提交文字的 textDidChange 通知，等到该通知才隐藏提示会漏掉输入法的临时文本。此路径没有发送请求或插入操作 ID。

只在 Companion 输入框的 NSTextStorage 变化时更新提示可见性，保留确认后才处理草稿的规则。紧凑和展开窗口分别用 setMarkedText 输入 n、ni，测取消、确认、清空和发送可用性。运行 swift test --filter testComposerPlaceholderDuringMarkedText。离屏图记录组字与取消，真实候选面板需在独立图形会话补验。

## Companion 的异常与排版回归 · 2026-12-19

- V23。行内 Markdown 处理吞掉公式转义符，短伪凭证及无冒号的翻译材料可能进入提取批次。分别在原文渲染和提取前修正。见 testReadableBlocksPreserveSymbolsAndStyles、testQuotedEnglishAndChineseTasksAreNotBackgroundEvidence。
- V24。界面向已完成的最后一轮展示了存储层不允许的重试操作。现仅在最后一轮失败、停止或中断时开放。空段也曾额外占用文本视图，现按段落设置间距并保留代码空行。见 testRetryOnlyForNonSuccessfulFinalAttempt、testMarkdownSpacingOnlyBetweenParagraphs。
- V25。用 SQLite 触发器令 completed 表写入失败，曾丢失尾段并把界面留在生成中。现将失败状态连同末段保存在内存，写入恢复后提交。持续故障下禁止无提示退出，不重发网络请求。见 testFailedCompletionCommitDoesNotStrandAStreamingTurn、testPersistentWriteFaultBlocksQuitUntilRecoveryWithoutResend。
- V26。拒绝内容也可能以 response.completed 结束。原先会被计入成功学习样本，现单独识别拒绝，保留文字且不推进学习。见 testRefusalIsShownButNotAcceptedAsLearnableCompletion。

## Companion 的条件偏好误用于其他主题 · 2026-12-19

V21 首次失败时，翻译菜单和翻译论文都因「翻译」命中同一条偏好。59ed52e 将具体领域与通用翻译条件分开匹配。先失败再通过的用例为 testSpecificPreferenceCannotFollowTranslationIntoUnrelatedSubject 和 testPaperTranslationPreferenceDoesNotLeakIntoMenuTranslation。适用范围仍取决于有限的主题词与模型理解。

## 启动和重开入口 · 2026-12-14

普通启动与管理窗口尚未创建时的重开曾共用浮窗入口。AppKit 的可见窗口标记也会计入浮窗，导致只显示浮窗时点击 Dock 不能恢复管理。依据新的入口约定，普通启动和菜单栏主点击复用管理窗口，Dock 重开时检查管理窗口本身和最小化状态。只有快捷键唤起浮窗。检查名称为 `launch/*`、`management/reopen-from-launcher`、`management/reopen-both-visible`、`management/reopen-minimized`，验证边界见[测试记录](testing.md#启动与图标入口--2026-12-14)。

## 并发生成成功后出现额外失败 · 2026-12-12

快速回归 `20261212T044319.630303Z` 的五条并发样例中，只向一条注入超时，最终有两条标记失败。对应 XCTest 进程的 `experience-organize` 操作先记录超时，随后在三个草稿提交之后记录 `experience-draft` 冲突。模型在主执行器上依次生成新快照，原来的异步仓储入口在入队前会切换执行器，较新的版本可能先写入。旧版本随后被 SQLite 版本保护拒绝。独立用例在 64 次并发保存中复现了 3 次冲突。

草稿快照和提交到串行队列的步骤现在保持在同一主执行器中，数据库工作仍在后台执行。保留过期写入保护、并发上限、超时与取消语义。运行 `swift test --filter 'testConcurrentDraftsReachSQLiteInRevisionOrder|testOneFailedParallelRequestKeepsOtherResultsByID'`。修复后连续五轮均通过，共 320 次并发草稿保存。此处只用隔离数据库和可控响应。

## 分类光点、列表选中与复制反馈 · 2026-12-12

- 内容库摘要卡用固定文本框的中线摆放 6 pt 色点槽，实际亮芯为 7 pt，字形落在框的上半部。构建 `20261212T040052Z` 中 7 张卡片亮芯均低 5 pt。五个初始分类的像素用例在修复前全部失败。改为亮芯和文字共同使用实际字形中线，分类弹层和精选卡复用相同定位。回归入口为 `swift test --filter CategoryAlignmentTests`。
- 原生表格可能先设置选中态、再安装列。读取箭头前先检查列数，防止空行访问导致 AppKit 异常。回归入口为 `InterfaceLayoutTests.testRowCanChangeSelectionBeforeColumnInstallation`。
- 原浮窗用一个反馈区同时呈现复制成功与持续插入错误，导致权限入口消失。复制成功改为原位勾选和辅助功能公告。桌面检查覆盖 `copy/permission-retained` 与 `copy/checkmark-resets`，不代表真实授权或外部插入通过。
- 滑块初版把字形区域的中心当作图层位置，导致原生图层锚点在左边时滑过目标。用实际锚点换算，连续点击从显示位置改向。检查 `segments/no-overshoot`、`segments/redirect` 和 `segments/reduced-motion`。

## 管理窗口与全屏关闭 · 2026-11-18

安装包 `20261105T165652Z` 的日志记录了进入全屏，此后到应用退出没有对应的退出全屏事件。隔离原生测试在旧窗口实现上复现了两处失败（`artifacts/tests/20261118T014736.936181Z/summary.json`）。

- 旧版检查 `management/reopen-keeps-launcher`（2026-12-14 起由 `management/reopen-from-launcher` 取代）：Dock 重开回调忽略了已有可见窗口，直接唤起曾经创建过的管理窗口。改为已有可见窗口时保留系统行为。原生检查同时验证无可见窗口时仍可重开管理窗口，以及管理窗口使用独立的 AppKit Space 策略。
- `management/native-fullscreen-close`：红叉保存草稿后直接隐藏全屏窗口，系统没有完成退出全屏。改为保存成功后请求退出全屏，在系统回调后隐藏窗口。重复点击共用一次关闭流程。验证退出通知、窗口隐藏及草稿落盘。
- 新工具链的 SwiftPM 使用嵌套资源目录，XCTest 也可能把模块资源放在测试包内。打包兼容两种资源目录，正式 App 从自身资源取素材，退出回归按测试包位置定位可执行文件。

在解锁的 Mac 上从仓库根目录运行 `python3 scripts/test-suite.py --tier desktop`。结果写入 `artifacts/tests/<UTC时间>/`。窗口诊断沿用 `management.window_state`，只记录关闭、退出全屏和保存失败等固定阶段。

## 测试分层 · 2026-11-06

从使用统计切回内容库时，原生验证曾在异步列表返回前打开详情。截图采集的等待掩盖了这个时序依赖。拆开截图后，失败报告 `artifacts/tests/20261106T144031.006948Z/summary.json` 记录了 `management/async-timeout`。验证改为等待指定条目出现在列表，再打开并核对同一 ID。原生两层均要求 `management/minimum-detail-loads` 证据。

## 工作台连续处理 · v0.6.1

| 问题 | 根因与修复 | 回归 |
| --- | --- | --- |
| 无法连续添加，新增会改写全部来源 | 识别入口限定空列表且整批共享 raw/source。独立保存待添加表单，新增批次用来源 ID 关联原文和链接，生成、作者原文、旧审核入口和正式保存都按条目解析来源。 | `WorkbenchContinuityTests`：两个来源、手改/确认/勾选保留、请求上下文、部分保存、重开及正式数据核对。 |
| 不能丢弃识别草稿，迟到任务会访问旧索引 | 工作台无移除入口，生成循环捕获旧条目数组。新增按稳定 ID 移除，取消当前任务并续跑剩余 ID；每次异步返回重新按 ID 和代次确认，关闭前持久化。 | `WorkbenchContinuityTests`：20→17、不生成入库、运行中和排队中移除、迟到回包、关闭重开。 |
| 全部保存后仍留下空双栏 | 完成态仅追加状态文案，未隐藏列表与面板。原生显示紧凑完成态并直达下一次录入。 | `ManagementV7Tests.testCompletionDoesNotLeaveAnEmptyListOrStaleEditor` 旧版失败1断言；原生 `workbench/compact-completion`、`continue-after-save`。 |
| 切换录入使未选分类的手动草稿发生无意变化 | 编辑器的空分类 ID 与候选的 nil 未统一，读取未修改表单也会写回。共用 `GeneratedPrompt(draft:)` 规范化。 | `workbench/append-source-visible` 在初次完整原生检查中失败；修复后比较旧条目的全部字段。 |

这些记录为后续开发保留根因和测试入口。系统实测与自动化测试分别列出；不把参数化测试或模拟目标当作真实跨应用验收。原始会话日志仅保存在开发机器的 `artifacts/`，不公开。

| 编号 | 现象 / 根因 | 修复与边界 | 回归入口 |
| --- | --- | --- | --- |
| PI-001 | Codex AXSelectedText 返回成功，但输入框仍空白 | Codex 使用一次标准粘贴，全文回读一致才确认；不自动重试、不发送 | `BugRegressionTests.testCodexUsesPasteAndUnchangedTextCannotPassVerification`；真实主框已验证 |
| PI-002 | 自定义编辑器的 AXGroup 被只看角色的规则拒绝 | 检查文本、选区与编辑能力，安全输入拒绝 | `testCustomEditableGroupIsAcceptedButReadOnlyOrSecureGroupIsNot` |
| PI-003 | 提前失败未更新最后结果，可能残留上次成功 | 捕获/插入早退都有独立操作 ID 与事件，保留完整历史 | `testServiceClearsOldSuccessAndLogsFreshPermissionFailureThenRecapture`、`DiagnosticLogTests` |
| PI-004 | 开启权限后仍沿用未授权时的捕获失败 | 使用当前权限，要求重新唤起捕获目标，不继续报“未授权” | `testNewPermissionRequiresRecaptureInsteadOfReportingPermissionDeniedAgain`、真实服务早退测试 |
| PI-005 | 负数快捷键索引可能越界；窗口配置缺少有限值检查 | 无效索引回退默认，损坏窗口框回退初始位置；允许外接显示器负坐标 | `testInvalidShortcutPreferencesFallBackToFirstOption`、`testRelatedMalformedWindowPreferencesAreRejected` |
| PI-006 | 系统开关已开，但重建后的临时签名程序仍无权限 | 使用有效开发证书保持身份；用户重新添加当前 `.app` 授权 | 实际进程 trusted 与签名检查；TCC 行为不能纯单测证明 |
| PI-007 | Codex 标准粘贴路径仍要求 AX setter 可写 | 按实际插入方法判断，Codex 的聚焦 AXGroup 可作为候选；明确只读/禁用/安全/不可读仍拒绝 | `PasteCapabilityTests.testObservedCodexGroupCanPasteWithoutAXSetters` 修复前失败、修复后通过；另测其他应用不扩大兼容 |
| PI-008 | 非文本控件可能因 value 可写被当作输入框；错误提示也不够明确 | 按钮、勾选框、单选框、滑块、弹出按钮和菜单项明确拒绝，提示重新从文字输入框唤起 | `testNonTextControlsRemainRejectedEvenWithWritableValue` 覆盖两种写入方式，修复前 12 个断言失败、修复后通过 |
| PI-009 | 新增异步退出排空后，MainActor Task 调用 terminate 进入 terminateLater 嵌套事件循环，主队列完成回调无法执行，进程卡住 | 先返回 terminateCancel，异步完成草稿与队列排空后再次退出；失败保留应用与表单 | `ManagementTests.testMainActorTerminationExitsAfterPendingUsageIsCommitted`：旧实现实测 3 秒超时失败，修复后进程正常退出且使用记录落盘；不依赖桌面截图 |
| PI-010 | 小窗超长标题只缩小 NSTextView 的 frame，文字布局仍有 234 pt 高，会绘制到下方页签 | 标题布局限为两行并截尾，保留完整 tooltip／原始字段；正文仍独立滚动 | `NavigationTests.testLongTitleDoesNotPaintBehindDetailControls` 修复前 234 > 52 失败，修复后通过；原生长内容截图复核 |
| PI-011 | 插入失败后 defer 无条件重新启用按钮，错误态仍能通过按钮／⌘Return 发起操作 | 已确认权限／目标／未确认写入失败保持禁用，复制不受影响；新目标捕获成功才恢复，剪贴板与快捷键暂态错误仍可重试 | `NavigationTests.testPermissionFailureDisablesInsertionAndPreservesCopy` 修复前失败；原生 `keyboard/blocked-command-return-no-route` 与恢复检查 |
| PI-012 | 管理窗口只具备普通缩放行为，应用仍为 accessory 辅助程序，缺少主全屏窗口配置 | 管理窗口增加 fullScreenPrimary，打开后切换 regular 并显式应用品牌图标；Dock 重开管理窗口，提供 ⌃⌘F | 原生 management/native-fullscreen-space 与 native-fullscreen-exit；真实绿色按钮 AX 从 zoom 变为 full screen，点击后记录 fullscreen-entered；application/branded-icon 对实际渲染像素校验 |
| PI-013 | 文字控件外框居中，但原生文字从框顶部绘制；数字／名称偏离箭头约 2 pt，搜索约 2.6 pt。条目还用包含行距的高度误判紧凑模式 | 统一用原生基线与字形边界对齐，输入基线保持稳定；侧栏与统计手绘文字共用字形居中，排行单元格按行居中，紧凑模式按宽度判断 | `NavigationTests.testIconAndVisibleTextShareCenterline`、`testRowSpacingDoesNotSelectCompactTextLayout` 修复前共 4 处断言失败、修复后通过；`testDrawnLabelsCenterVisibleInkInBothCoordinateDirections` 验证绘制方向。完整套件与 19 张当前截图独立复核通过 |
| PI-014 | Dock 图标有白色正方形；AppIcon.png 将圆角黑色底板外围白色画布保存为不透明像素，运行时与 ICNS 均沿用该源图 | 保留品牌标志和黑色圆角底板，imagegen 去除外围白底；源图与运行时共用透明 PNG，构建重新生成 ICNS | `NavigationTests.testAppIconHasTransparentCanvasOutsideDarkTile` 旧图 8 个透明断言失败；原生 `application/transparent-icon-canvas` 同时检查源图、运行时图标和打包 ICNS，完整套件通过。已正常重启；Dock 工具目标超时，未目测实际 Dock |

| PI-015 | 捕获没有外部目标/聚焦元素时未保存失败状态，插入时误报「原输入框已失效」 | 捕获开始即设为 `noTextFocus`，只有完整捕获成功才清除；保留权限/安全/非文本判断及真实目标失效校验，不重试、不猜目标 | `BugRegressionTests.testCaptureWithoutInputReportsNoTextFocusAndNeverWrites` 覆盖 nil/自身应用，修复前 4 个断言失败；成功捕获/真实插入另以用户操作与日志验收 |
| PI-016 | 普通主框实际为空，CSS 占位装饰却被 AXValue/字符数/范围读取计作 16 个单位；预期全文错误地保留了提示，插入后误报 unconfirmed 并重开浮窗 | 真实空框采集确认 ProseMirror 根与 placeholder 标记同时存在。共用读取器仅在 Codex AXTextArea、标记齐全且零起点选区时解析为空；稳定性复读、原目标、选区和全文校验保留。修复通过自动化及当前环境真实空框插入：全文回读一致、剪贴板恢复、成功收起 | `TargetTextTests` 的 4 项测试在修复前 7 个断言失败，修复后通过；包括真实正文恰与提示相同、不同长度/语言提示、非零/未知选区、其他应用/角色、输入后标记消失等边界 |

合并编号说明：main 的 `9a7fd0c` 原用 PI-009／PI-010 表示焦点提示与空框占位问题；本分支已有同号 UI 缺陷，合并后分别记为 PI-015／PI-016。历史验收记录保留原编号及映射。

## 系统排查中应保留的判断

- 多次按插入不等于多次捕获。更换目标需先收起浮窗，在新输入框确认光标，再重新唤起；仅切换 Prompt 不改变目标。
- 用户曾报告“两个框都失败”，但日志显示多次复用同一个 AXButton 目标；重新在普通框键入测试文字并完整唤起后，真实插入通过。不要根据口述次数猜目标数量，也不要为绕过错误把按钮放行。
- 锁屏导致过截图和窗口动画时序检查失败；同构建解锁后通过。保留环境与失败报告，不删断言、不拿旧截图冒充新运行结果。
- UI QA 的所有唤起路径都必须捕获 nil，不能测试时读取外部输入框。验证进程不注册全局快捷键，使用临时 SQLite。

## SQLite 与异步界面防护

`SQLiteRepositoryTests` 覆盖首次事务导入、重启不重复、不覆盖编辑/复活删除、损坏与高版本库保留、并发初始化、Unicode/NUL 保真、参数绑定。通过 SQLite authorizer 禁止正文列读取，证明分类/列表不提前加载正文。

`LibraryLoadingTests` 覆盖迟到详情不能覆盖新页面、读取失败不能插入旧 Prompt、重新读取恢复、选择记忆及完整 Prompt 原样传递。这些是预防性回归，不冒称均曾在用户环境发生。

`InsertionTests` 继续覆盖 UTF-16/emoji 选区、未写入与重复内容不能通过确认、多个剪贴板条目/类型恢复，以及后来用户复制内容不被覆盖。套件查看工具防止缺失截图或单项失败被顶层 passed 掩盖。

## 后续兼容性：question 自由回答框

该框曾显示文字已插入、未提交，但 AX 回读少两个连续空行，其他字符一致。没有足够证据区分编辑器实际合并空行与 AX 回读省略；因此保留 unconfirmed，不宣称完整格式兼容。

用户明确普通主输入框才是 Stage 1 目标，这个问题延期，不继续阻挡阶段交付。`InsertionObservationTests` 确保差异诊断不能绕过严格全文校验：忽略空行后相等并不算成功，前缀缺失或空白被裁剪同样不通过。

后续修复在这里记录最短复现、根因、修复边界、测试函数及未覆盖范围；实际源码历史以 Git commit 为准。

| PI-017 | v0.3 新增整理/凭证控件放入元信息滚动内容后，最小编辑窗口初始看不到操作；采用新分类后未等待布局就滚动，名称输入框也会部分裁切 | 整理和钥匙固定在信息面板底部，字段单独滚动；采用新分类先布局再让整个名称输入框可见 | `GenerationTests.testMinimumEditorKeepsGenerationAndKeychainActionsVisible`：旧布局实跑 4 处断言失败，修复后通过；原生 `categories/new-name-entire-control-visible` 与候选/新分类截图。真实 API 不在此视觉测试范围 |

| PI-018 | 保存任意条目时无条件清除唯一 editor 草稿槽，会误删另一条未完成草稿；批量实验复用了正式 repository，暴露了该所有权缺失 | 仅当草稿 entry.id 与本次保存 ID 一致时，在保存事务内清除。其他草稿原样保留 | `ManagementTests.testSavingAnotherEntryPreservesUnrelatedEditorDraft` 修复前实测失败，修复后通过；20 条真实实验前后比对正式伴随库草稿与使用事件不变 |


## 2026-11-01 · 阅读 V2 分类颜色回归

| 编号 | 根因 | 修复范围 | 验证 |
| --- | --- | --- | --- |
| PI-019 | 动态分类已贯通保存与查询，但 Theme / Dot 仍按五个初始 ID 查色，新增 ID 落到中性色 | 按 SQLite 完整分类顺序循环五色；侧栏、详情、编辑选择、浮窗与统计统一传入实际列表，复用现有柔光资源 | `NavigationTests.testGrowingCategoriesCycleColorsAndScrollWithoutMovingNavigation` 检查第六类颜色／圆点、26 分类滚动及固定主导航；完整原生检查通过。根因由旧源码确认，未运行修复前用例；当前实拍显示正式第六黄、第七蓝 |


## 2026-11-02 · 常用安装位置未更新

| 编号 | 根因 | 处理 | 验证 |
| --- | --- | --- | --- |
| PI-020 | v0.3.1 仅打开独立审查包，实际常用 Build 路径仍为 v0.2.0；后续从旧入口重开就回到旧 UI | 正常退出、备份旧包与两库，校验后复制同一签名 v0.3.1 到常用位置，重新启动；交付检查补入 development.md | 更新前实际 PID 路径和 build=20261030T162750Z；更新后同路径 PID=46702、build=20261101T044439Z，签名／逐文件摘要一致；原生三页阅读与七分类可见，两库所有用户表比对不变。安装断言和记录在 artifacts/installation/20261102T130352/report.json；未改客户端源码，不以旧完整套件冒充本轮重跑 |


## v0.4 开发回归 · 2026-11-03

| 编号 | 根因 | 修复与证据 |
| --- | --- | --- |
| PI-021 | 恢复 pending 请求时改成 failed，但草稿版本未推进，后续同版本内容校验冲突 | 恢复状态改变同步推进版本；ExperienceTests.testInterruptedRequestCanReopenAndPersistWithoutRevisionConflict 修复前真实失败、修复后通过 |
| PI-022 | Fetch 的 X 标题与正文重复、后附回复；将整个页面交给识别会混入评论 | 只对完整引号匹配且无续行的已知单行格式取主体，未知／多行完整保留；识别提示词限定主体作者。DeepSeekClientTests.testSocialFetchDoesNotAttributeRepliesToTheLinkedAuthor 修复前失败，真实 X 复验识别20条；语义仍需审核 |
| PI-023 | 审核原文复用长文本编辑容器，隐藏切换时实际截图为空；来源只读字段还出现多行裁切 | 原文改用现有只读 TextDocument；来源限单行并保留全文 tooltip。修复前后原生截图存档，experience/original-visible 与原句保真检查通过，不以字符串存在替代目测 |
| PI-024 | 首次点讨论无条件覆盖 input；消息达到500后追加会使草稿永远无法校验保存；X裁切还可能丢失多行作者续文 | 开场独立于未发送输入；变更前预留用户／回复名额；多行和未知格式原样保留。三个最小回归修复前3测试11断言失败，修复后通过；独立复核仅对此批修复判 resolved/ship |

## 经验识别过度拆分 · 2026-11-03

| 编号 | 根因 | 修复与验证 |
| --- | --- | --- |
| PI-025 | 只验证引用是原文子串，允许同一条切碎、漏条件、重排与重叠；只靠提示词保持作者编号不可靠 | 请求前锁定 sourceUnits，顶层连续编号一一对应，无编号只允许合并相邻整段。拒绝不合边界结果，输入、来源和草稿保留可重试。ExperienceTests.testExtraction* 修复前新增8断言失败；边界失败重开／重试案例通过。独立审查又发现单行从1开始及第100条漏认，追加用例先失败后修复，第二轮只对这两项评分resolved／ship。最终108 Swift／9 Python／147原生检查／29图全通过，见testing.md。无真实API、正式数据改写或安装；不追改旧条目。 |

## PI-026 · V6 仅粘贴 Prompt 后立即退出可能漏存

复核发现 finish 仅检查 items/input；手动模式先填 Prompt、原文为空且未到 350 ms 自动保存时，退出不会排空该内容。修复 guard 同时检查 manualPrompt 与来源，全部批次保存后清空 manualPrompt。最小回归 ExperienceTests.testPromptOnlyManualDraftFlushesOnImmediateClose，覆盖立即结束并从新 repository 重开。旧输入与消息仍保留。

## 管理 UI 修复 · v0.5.1 · 2026-11-04

| 编号 | 根因与修复边界 | 回归证据 |
| --- | --- | --- |
| PI-027 | Figma category 使用手写示例数组，错误混入「先说明改动」；App 的 SQLite category_id＋搜索 AND 原本正确，但切换时旧 rows 未立即清空，会在新分类标题下暂留旧卡片。修正示例为编码3条；App 发查询前清空旧 rows/详情/计数，代次与页面拒绝迟到响应，不改 SQL。 | ManagementTests.testCategoryIDAndSearchIntersectionNeverMixesRequirementsIntoCoding 修复前已通过；ManagementFilteringTests.testChangingCategoryImmediatelyClearsOldRowsAndRejectsEarlierQueries 修复前真实失败，修复后通过。 |
| PI-028 | 新确认流程初次接入后，审核集合仍按非空 Prompt 动态过滤，左列表旧索引与新集合错位。空 Prompt 保留候选集合，列表回调传稳定 ID，确认仍在字段旁拦截必填错误。 | ManagementInteractionTests.testClearingPromptKeepsReviewRowsAndStableSelectionUntilCorrection 修复前5断言失败；修复后可切B、返A保留空值，空值不可确认。独立 verdict仅对此项判 resolved。 |
| PI-029 | Figma 部分保存页沿用原20条共享计数变量，列表已19条但底部仍0/20；菜单手动锚点误用整屏坐标，SWAP 删除确认继承角落位置。 | 剩余19／4／0各使用对应状态；菜单改相对触发器锚定，删除独立居中并按原详情 ID 取消。真实网页验证，证据 artifacts/management-v7-fixes/；这些是原型，不是 SQLite/API 验收。 |

## V7 完整移植 · v0.6.0 · 2026-11-04

| 编号 | 根因与修复边界 | 回归证据 |
| --- | --- | --- |
| PI-030 | 原位编辑初次接入时，根视图在详情容器缩放前使用旧 bounds 布局，最小窗口右侧超出屏幕。改由详情容器更新 frame 后再布局其编辑器及底部动作。 | 修复前 management-inline-minimum 截图真实裁切；新原生检查同时验证 editor.frame == preview.bounds、转换到 root 的字段与按钮边界，不再仅检查子视图自身 bounds。 |
| PI-031 | 生成时手改触发 cancel，同步 onChange 先读到旧候选并替换当前编辑器。先赋最新候选及确认状态再取消，保留同一编辑器和焦点。 | ManagementV7Tests.testEditingDuringGenerationKeepsActiveEditorAndRejectsLateResponse：真实控制器＋可控制迟到结果，断言编辑器 identity、最新手贴和无新建议。 |
| PI-032 | 隐藏的 GeneratedPromptEditor 为零尺寸，CGRect.insetBy 大于尺寸返回无穷原点，AppKit 报 NSLayoutConstraint 超限。LLDB 在 _NSLayoutConstraintNumberExceedsLimit 的实际栈定位到该空态标签布局。 | 用有限原点和非负宽高代替 inset；最新完整 Swift／原生日志不再报此警告，inline候选采用与隐藏布局回归通过。调试器的截图失败不作原生验收。 |

## 每周精选版的浮窗与本地阅读 · 2026-12-01

| 根因 | 修复和回归入口 |
| --- | --- |
| 深色实底盖住了浮窗的 behind-window 材质 | 普通模式使用 55% 不透明度的中性遮罩。「减少透明度」仍使用实底。`NavigationTests.testLauncherTintAllowsBackdropUntilTransparencyIsReduced` 在 `997ed46` 的普通和增强对比度模式下均先失败 |
| 查看短 Prompt 也会排版隐藏的长原文。V7 长文预览在显示首屏前强制排完整篇 | 浮窗只排当前分段，管理阅读和工作台原文使用原生可滚动文本视图。`testDetailFormatsOnlyTheVisibleSegmentAndReloadsEdits` 在基线先失败。`testLongReadingDocumentCanScrollToEndAndReflowAtMinimumWidth` 检查长文末尾、全选和缩放 |
| 网格搜索只丢弃迟到的 UI 结果，串行队列仍执行已经过期的查询 | 取消尚未开始的搜索，已经开始的查询继续受代次检查约束。`ManagementFilteringTests.testSupersededQueuedSearchesOnlyLoadTheFinalGrid` 核对查询日志与最后的网格内容 |
