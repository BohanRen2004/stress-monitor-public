# StressMonitor

一个 Apple Watch 压力与恢复 App：iPhone App + Apple Watch App + 表盘小组件。思路参考 StressWatch、WHOOP 和 Grow：

**HealthKit → 个人基线 → 透明的分数（压力、恢复、负荷、睡眠）→ iPhone 和手表上的几个页面。**

没有服务器、没有账号、没有数据库、没有第三方 SDK。健康数据只在你的 iPhone 和 Apple Watch 上读取和计算，App 对健康数据只读不写，也不收集任何数据（见各 target 里的 `PrivacyInfo.xcprivacy`）。

> 本 App 给出的是 **estimated physiological stress（估算的生理压力）** 和同类的估算值，不是医疗测量，不用于诊断任何疾病。睡眠、生病、咖啡因、酒精和运动都会影响 HRV 和心率。

## 功能

### iPhone

整个 App 由一个会变表情的“小家伙”说话：橙红色 = 紧张，黄色 = 有点紧张，绿色 = 很轻松，灰色 = 没测到或读数太旧，蓝色 = 恢复，紫色 = 睡眠。整页背景跟着状态变。设计标准：一个什么都不懂又非常挑剔的人，不用学就能用。

三个标签页，设置在右上角：

- **今天**：现在压力怎样（一句话 + 小家伙 + 一个按钮）、几分钟前测的、今天几个时段各是什么状态。读数超过 4 小时会变灰，告诉你怎么测一次新的。
  - **为什么**：心跳、心跳间隔（HRV）、安静时的心跳，各自和平时比
  - **今天一整天**：顶上 7 个小家伙是最近 7 天，点一个就看那一天。每次清醒读数连成一条线（睡眠时段用紫色标出），下面是那天的睡眠、步数、呼吸、HRV 和安静时的心跳（都直接说比平时高还是低）、记过的感受
  - **记下我的感觉**：点一个表情；离开页面时才保存，所以点错可以撤销。“以前记的”会说估算和你的感受对不对得上
  - **一起呼吸**：小家伙变大时吸气（4 秒）、变小时呼气（6 秒），1 分钟或 3 分钟
  - **跟我说说**：用自己的话说哪里不舒服（例如“我一直咳嗽，好像发烧了”），小家伙对照睡着时的心跳、手腕温度、睡眠等和平时比，再说几句。文字由 iPhone 自带的 AI（Foundation Models，iOS 26 起，需要支持并打开 Apple 智能）在本机生成；不支持的 iPhone 用固定回答。聊天不保存、不上传。数字、“什么时候看医生”和危险情况（胸口痛、喘不上气、轻生念头，直接给出求助电话）都由 App 自己的规则负责，AI 的回答出现病名、药名或编出来的数字就不显示（`StressCore/BodyTalk.swift`）
- **趋势**：一天里什么时候最容易紧张（小家伙站得越高越紧张，点一下看那一段）
  - **最近 7 天**：每天一句话，点一天看详情，以及和前一周比；**最近 30 天**：轻松 / 压力不小的天数、各状态占比、HRV 和静息心率曲线；**以前的每个月**：每个月一个小家伙和一句话，最多往前 12 个月，点一个月看每一周，这个月和上个月同期比
  - **什么会影响你**：不用手记，自动比较睡够 7 小时、晒太阳满 20 分钟、走路比平时多的日子和其他日子的压力（每边至少 5 天才比，至少 7 天且平均差 4 分以上才下结论，`StressCore/Habits.swift`）；下面是喝酒、晚餐太晚等手动记录与第二天恢复的关系
- **身体**：恢复得怎样（0–100，55% 睡眠时 HRV + 25% 静息心率 + 20% 睡眠），下面是睡眠（时长、分期、只点出和你最近 14 晚不一样的体征）、活动量（先说现在该做什么：晒太阳、走走还是歇着；晒太阳、步数、运动和平时比；心脏用力 0–21，Edwards TRIMP）、心脏、身体年龄、睡前记录
  - **心脏（测试功能）**：读取 Apple “心电图” App 的记录并画出波形，显示 Apple 自己的结论和当时的压力；显示血压计同步到“健康”的血压。本 App 不自己判断心律，也不估算血压
- **通知（设置页打开，每种可单独关）**：每次新读数（「HRV 63 ms · 状态平静 · 19:43」加一句话，每小时最多一条）、每小时压力小结、睡醒后的睡眠小结（时长和达到平时所需睡眠的百分比）、压力变高或缓下来（一直紧张时约每 30 分钟提醒一次，连续最多 3 次，之后安静到缓下来或满 2 小时；手表开了高压力提醒时由手表来发，手机不重复发）、睡前每日回顾（整体状态、睡眠、步数、运动分钟）。全部在 iPhone 本地计算和发送，没有推送服务器。iPhone 收到手表新数据时由 HealthKit 后台唤醒，所以可能晚到。“早上”“晚上”不按时钟猜：从最近 14 天的睡眠记录学出平时的入睡和醒来时间，平时睡觉的时段（且今天的睡眠还没写入健康）不发读数类通知，每日回顾在平时入睡前约 1 小时发；读数和小结是静默通知，不响铃
- 打开 App 时就会计算压力分并把 30 天基线发给手表；从后台回到前台超过 10 分钟或跨天会自动刷新

### Apple Watch

- **手表 App 两页（转表冠上下翻）**：
  - **此刻**：小家伙 + 一句话。压力高时点它就开始 1 分钟呼吸，放松时点它看详情（和平时比、今天的压力线、HRV 线）
  - **今天**：一列文字：记感受、呼吸、今天的压力、睡眠、步数、日照、高压力提醒开关（约每 30 分钟一次，连续最多 3 次）、刷新
  - 感受记录和呼吸次数只存在本地（30 天）并在手表和手机之间同步，不写入“健康”
- **表盘小组件**：圆形、长方形、行内、角落四种样式。手表锁定时数值会被隐藏
- **基线同步**：手表本地只保留最近的健康数据，所以用 iPhone 通过 WatchConnectivity 发来的 30 天清醒基线打分；超过 3 天没收到，或者收到的是旧版本 App 算的基线，就改用手表自己的数据
- “x 分钟前检查过健康数据”，以及手动刷新
- **过期提示**：读数超过 4 小时会变灰并提示可能已过期，表盘小组件也会自动变灰
- **后台更新**：新的 HRV 读数会通过 HealthKit 后台推送唤醒手表，另有大约每 15 分钟一次的后台刷新（watchOS 决定实际频率）
- **省电**：自动刷新 5 分钟内最多一次；有手机基线时只查今天的数据，旧数据不查心率；表盘只在分数变化时重载，也省 WidgetKit 的刷新额度

公式、阈值和 WESAD 公开数据集上的验证结果见 [docs/ALGORITHM.md](docs/ALGORITHM.md)。

## 语言

App 支持英文和简体中文。iPhone 上可以在 App 的“设置”页切换（跟随系统 / English / 简体中文），也可以在系统的 设置 > StressMonitor > 语言 里切换。Apple Watch App 和表盘小组件跟随手表本身的语言。

翻译放在 `Shared/Localization/zh-Hans.lproj/Localizable.strings`，代码里用 `tr("英文原文")` 取字符串。`python3 scripts/check_strings.py` 会检查是否每条文字都有中文翻译，CI 每次都会跑这个检查。

## 项目结构

```
Packages/StressCore/        纯 Swift 算法包，不依赖 HealthKit，可以单独 swift test
  Baseline / StressScorer / StressAnalysis   基线和压力分，手机、手表、小组件共用
  Recovery / Strain / Sleep / BodyAge / DailySummary   “身体”页的各项指标
Shared/                     手机和手表共用
  Health/HealthKitService   HealthKit 封装：唯一的 HKHealthStore、串行的授权请求、HRV 查询
  Core/                     App Group 存储、演示模式开关、颜色
  Design/Buddy              小家伙（表情、颜色）和每种状态的整页配色
  Widgets/                  小组件的时间线和画面，手机和手表共用
  Localization/             中英文字符串（tr()）
StressMonitor/              iOS App（SwiftUI + Swift Charts）
  StressViewModel / WatchSync   压力分，以及把基线发给手表
  Design/PageKit            导航和每页共用的积木（标题、按钮、一行、条形）
  Today/  Trends/  Body/  Heart/  Settings/   各个页面
StressMonitorWidgets/       iPhone 桌面和锁屏小组件（内容在 Shared/Widgets）
StressMonitorWatch/         Apple Watch App（接收基线、打分、后台更新）
StressMonitorWatchWidgets/  表盘小组件（WidgetKit）
validation/                 用 WESAD 数据集验证压力分的脚本（只在 GitHub Actions 里跑）
  mirror/                   评分规则的 Python 对照实现：单元测试里的期望值由它算出；replay.py 用诊断页导出的真机读数回放新旧算法
project.yml                 XcodeGen 配置，用来生成 .xcodeproj
```

## 构建和测试

没有 Mac 也可以：每次推送，GitHub Actions 都会在云端 Mac 上

1. 跑 StressCore 的单元测试（`.github/workflows/build.yml`）
2. 用 Debug 和 Release 两种配置编译 iPhone App、Watch App 和两边的小组件
3. 用演示数据在模拟器里截图（`.github/workflows/screenshots.yml`，截图在 `screenshots` 分支）
4. 改了算法时，在 WESAD 数据集上重新验证（`.github/workflows/validate.yml`，结果在 `validation-results` 分支）

在 Mac 上（Xcode 15 或更高，iOS 17+ / watchOS 10+）：

```bash
brew install xcodegen
xcodegen generate
open StressMonitor.xcodeproj

# 算法测试
swift test --package-path Packages/StressCore
```

上真机前：

1. App 的身份只在 `project.yml` 的 `APP_BUNDLE_ID` 和 `APP_GROUP_ID` 两处设置，手表、复杂功能的 Bundle ID 和 App Group 都由它们推出来。
2. 上 TestFlight：在 GitHub 仓库设置的 Secrets 里填好四个值（见 `.github/workflows/testflight.yml` 顶部），然后在 Actions 里手动运行 TestFlight 工作流：先选 `sign`（签名并检查，首次会向 Apple 注册 Bundle ID），在 App Store Connect 建好 App 后再选 `upload`。选 `package` 只打包检查，不需要任何密钥。`scripts/verify_bundle.py` 会先检查手表是否内嵌、ID 是否一致、HealthKit 权限是否签进去。
3. 用配对了 Apple Watch 的 iPhone 运行才有真实数据。iPhone 模拟器上在设置里点“Demo data”，手表用启动参数 `-demo YES`（手表上已去掉演示按钮）进入演示模式（只在 Debug 构建里有）。iPhone 截图参数：`-tab today|trends|body|settings`、`-screen why|day|feel|breathe|week|sleep|…`（见 `Screen`）、`-state calm|moderate|stale|nodata`、`-welcome 1|2|3`。手表截图参数：`-page today`、`-scroll activity|trend`、`-sheet detail|breathe|mood`。

## 路线图

- **V0.1** HealthKit 读 HRV → 个人基线 → 压力分数 → iPhone 首页
- **V0.2** Apple Watch App + 表盘小组件
- **V0.3** 恢复分、负荷、睡眠、训练准备度、身体年龄、14 天趋势；Heart 测试页
- **V0.4** 压力分加入“测 HRV 时的心率”，并用公开数据集 WESAD 验证
- **V0.5** 中英文界面，App 内切换语言
- **V0.6** 手表 MVP：心率、趋势、刷新、更新时间、过期提示
- **V0.7** 开发者诊断页（在真机上核对 HealthKit 数据）、TestFlight 准备、界面重新设计
- **V0.8** 压力分只给清醒时的读数打分，并和清醒时的基线比；睡眠时的读数改用于恢复分，和过去每晚的睡眠比
- **V0.9** 手表端重新设计：“此刻”一眼看懂页 + “今日”卡片页，新增感受记录、呼吸练习、日照、步数；iPhone 压力页新增感受记录、呼吸、“感受与估算对照”（30 天里每种感受对应的平均压力分），两端同步
- **V0.10** iPhone 本地通知：每次新读数、每小时小结、睡眠小结、压力明显变化、每日回顾，设置页可分别开关；按个人睡眠作息避开睡觉时段
- **V0.11** 参考 StressWatch：新增 Trends 页（一天里什么时候压力大、月度对比、工作日统计），Today 页睡眠生命体征，Stress 页“今日至此”和“最近一次读数”解释
- **V0.12** 按“什么都不懂又很挑剔的用户”改第一批：首次打开的引导页（先说明再请求权限），没读到数据时说明原因和去哪里打开权限，Today 页最上面先用一句话说压力，超过 4 小时的读数变灰并改叫“上次压力”，恢复和压力圆盘以文字为主并标出两端含义
- **V0.13** 全新界面：会变表情的小家伙说话，整页颜色跟着状态变，五个标签页并成三个（今天 / 趋势 / 身体），去掉所有卡片和圆盘；手表和引导页同一风格；感受记录可以撤销
- **V0.14** 能直接看到 HRV：手机“身体”页和手表第二页第一行，点进去是最近一次的数字、你平时的范围和前六天的平均；修好手表放下手腕后呼吸练习一直停在“呼气”
- **V0.15** 更直白：可以翻看最近 7 天的每一天和以前的每个月；自动找出睡眠、晒太阳、走路和压力的关系；活动量页先说该做什么；分数换成“比平时高还是低”；首页加上“和你平时比”的刻度。新读取“日照时间”，更新后第一次打开会再请求一次“健康”权限
- **V0.17** 每天告诉你恢复得怎么样、今天适合多累：首页最上面直接看到，手表多了一页，睡醒后可以通知；目标按你自己平时的量来定，并换算成快走或慢跑几分钟。手表上可以“现在测一下”（一分钟连续测心率，不保存运动记录）
- **V0.17.1** 修正睡眠时长：没有分期的睡眠不再被漏掉，一天里的几段睡眠都算进去，和苹果“健康”一致
- **V1.0** App Store 发布（需要付费开发者账号、App 图标、隐私政策）

## 说明

- Apple Watch 的 HRV 不是连续采样：只在静止时测量（watchOS 27 上大约每 5 分钟一条，旧系统一天只有几条），活动时没有读数，所以这里是“压力趋势”，不是实时压力传感器。
- 哪些读数是睡眠时测的，由“健康”里的睡眠记录决定（戴着手表睡觉并打开睡眠追踪），不按钟点猜。没有睡眠记录时，所有读数都按清醒读数处理。手表 App 也要读睡眠记录，所以更新到 V0.8 后第一次打开手表 App 时可能会再请求一次“健康”权限。
- HealthKit 不会告诉 App 用户是否拒绝了读取权限，被拒绝时只是查不到数据。没数据时请到 设置 → 健康 → 数据访问与设备 里检查。
- iPhone 首次打开时先显示三页引导，点“继续”后一次性请求压力分和 “身体”页需要的全部读取权限；心电图和血压只在第一次打开“心脏”时才请求。
