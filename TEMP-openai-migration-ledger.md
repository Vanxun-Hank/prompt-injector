# OpenAI 迁移记录

用户要求实施全部模型调用迁移并支持并发，选择由 App 直接读取公开网页、失败时粘贴。基线为每周精选分支 `161362d`。

| 工作负载 | 路径与校验 |
| --- | --- |
| 经验识别 | Responses，严格 experiences schema，逐字核对引用和编号顺序 |
| 单条、批量、重生成 | 每条独立 Responses 请求，严格候选 schema 和本地分类验证，同时最多 3 条 |
| 已有讨论记录 | 兼容按顺序传递本条历史，接收完整 assistant 文本 |
| 公开网页 | 客户端直接读取 HTTPS 原文，失败时允许粘贴 |
| 每周精选 | 沿用已验证的 Responses 网页搜索和来源验证 |

共用现有 OpenAI 模型和凭证。使用标准处理层、medium 推理、完整非流式结果和本地会话状态。普通生成关闭工具，周刊继续使用其已有的搜索工具。服务端不存储 Response（store=false），账户级保留条件与数据驻留由实际账户配置决定。没有引入 WebSocket、跨请求推理状态、上下文压缩、显式提示缓存或工具编排。系统提示与输入数据保持分离。

用户选择 App 直接读取公开网页，读取失败提示粘贴。沿用本机已配置的每周精选 OpenAI 凭证，无需创建新 key。

本地协议测试验证请求与响应，工作台测试控制延迟、完成顺序、失败和取消。真实模型速度和质量需要独立的付费验收。[Responses API 参考](https://developers.openai.com/api/reference/resources/responses/methods/create)
