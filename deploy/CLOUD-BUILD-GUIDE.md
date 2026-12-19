# 云编译与 Windows 本机签名安装指引

用途：在没有 Mac 的 Windows 本机，把 `ios/` 的 SwiftUI 客户端编译成可安装的 IPA，并用本机已装的爱思助手装到 iPhone。

依据：`deploy/SIDELOAD-GUIDE.md`、`docs/decisions/ADR-011.md`（用户拍板免费 Apple ID 侧载）、`docs/SPEC.md`。

> **手机无法连接电脑时**：若 iPhone 为 iOS 27+ 且不愿付费，走免电脑路径 `deploy/NO-PC-INSTALL.md`（a-Shell + siboot 本机自配对，全程不用数据线）。本文档第 5 节的爱思助手路径作为退路保留。云编译工作流已在原归档/单测基础上增加一步：把 IPA 发布为 GitHub Release（tag `ipa-latest`），手机 Safari 登录 GitHub 即可下载到「文件」App，无需从电脑拷贝。

---

## 1. 为什么必须走这一步

iOS App 从 Swift 源码变成能装进手机的 IPA，编译环节需要 Xcode 与 iPhoneOS SDK，二者只随 macOS 提供。Windows 上没有任何官方途径编译 SwiftUI iOS App，也没有 Xcode 的签名与真机调试能力。

本机实际条件（已核实）：

| 项 | 状态 |
|---|---|
| 系统 | Windows 10 + Git Bash |
| Xcode / Swift / iPhoneOS SDK | 无 |
| 爱思助手 | 已安装 9.21.010 |
| Apple Mobile Device Service | 运行中（iPhone USB 驱动可用） |
| iPhone 当前连接 | 未连接，只有历史设备记录 |

因此拆成两段：

- 编译：交给 GitHub Actions 的 macOS runner（真实 Apple 硬件，合法云服务），产出未签名 IPA。
- 签名与安装：Windows 本机用爱思助手配合用户自己的免费 Apple ID 完成，7 天重签也在本机完成。

---

## 2. 前置条件

1. GitHub 账号（免费即可），新建一个**私有仓库**。
2. iPhone 与数据线；本机爱思助手已安装；Apple Mobile Device Service 处于运行状态。
3. 一个 Apple ID（免费账号即可，不要求开发者账号）。若开启双重认证，签名时按提示输入验证码。
4. GitHub Actions 免费额度：私有仓库每月 2000 分钟，macOS runner 按 10 倍折算，约合 200 分钟实际 macOS 时长。一次编译约 5 至 15 分钟，日常重编译足够。

---

## 3. 首次：推送代码到私有仓库

在本机 Git Bash 执行（把占位符换成你自己的仓库地址）：

```bash
cd C:/Users/Administrator/WorkBuddy/spaces/2026_12_19_14-42-28

git init
git remote add origin https://github.com/<你的用户名>/<仓库名>.git

git add .
git commit -m "Initial import: photo backup iOS client and Go server"
git branch -M main
git push -u origin main
```

根目录 `.gitignore` 已排除本机工具链、运行时数据、下载的 zip、验收产物与 `.env`，不会把 `BaBe-unsigned.ipa` 或配对凭据推上去。

必须确认以下两个文件进入了仓库，否则云编译会失败：

- `.github/workflows/build-ipa.yml`
- `ios/PhotoBackup.xcodeproj/xcshareddata/xcschemes/BaBe.xcscheme`

后者是共享 scheme。原工程没有 `xcshareddata/xcschemes` 目录，Xcode 在非交互环境（CI）不会自动生成 scheme，`xcodebuild -scheme BaBe` 会报找不到 scheme。此文件已补齐并指向工程内两个真实 target（BaBe 与 BaBeTests）。

---

## 4. 触发云编译

1. 打开仓库页面，进入 Actions，选择左侧 `Build unsigned iOS IPA`。
2. 点 `Run workflow`，`run_tests` 保持 `true`（会同时在 iOS 模拟器上跑 Xcode 单元测试，把客户端代码能否编译这个问题一次性暴露出来）。
3. 等待约 5 至 15 分钟。工作流做四件事：
   - 打印 Xcode 与 SDK 版本、列出工程 scheme；
   - 选一台可用 iPhone 模拟器执行 `xcodebuild test`；
   - `xcodebuild archive` 产出未签名 Release 归档（已设 `CODE_SIGNING_ALLOWED=NO`）；
   - 把 `.app` 打成 `BaBe-unsigned.ipa` 并上传为制品。
4. 成功后在 Actions 运行页底部下载 `BaBe-unsigned-ipa` 制品，解压得到 `BaBe-unsigned.ipa`，放到本机任意固定位置，例如 `C:/Users/Administrator/Downloads/BaBe-unsigned.ipa`。制品保留 30 天。
5. 若出现红灯：把**失败步骤名 + 完整报错输出**发回，用于判断是工程配置（scheme、签名设置、部署目标）问题还是真实的 Swift 编译错误。不要通过删代码或弱化断言换绿。

注意：单测步骤只在手动触发且 `run_tests=true` 时执行；push 触发只做归档，节省 macOS 额度。

---

## 5. 签名并安装到 iPhone（手机连上电脑后执行）

当前 iPhone 未连接，以下为待执行步骤。

1. 用数据线把 iPhone 接到这台电脑，解锁手机；弹出「要信任此电脑吗」时点「信任」并输入锁屏密码。
2. 打开爱思助手，确认设备页能显示设备名、UDID、iOS 版本。若未识别，检查 Apple Mobile Device Service 是否运行、换数据线或重插。
3. 进入「工具箱」→「IPA 签名」（部分版本在「应用游戏」页的「签名安装」入口）。
4. 选择 `BaBe-unsigned.ipa`，按提示添加 Apple ID。免费账号可用；双重认证按提示输入验证码。爱思助手会读取已连接设备的 UDID，用该 Apple ID 生成临时证书与描述文件并重签 IPA。
5. 签名完成后选择安装到设备，或用「应用游戏」→「导入安装」把签名后的 IPA 装进 iPhone。安装的是同一个 bundle id `com.personal.photobackup`，显示名为「相册备份」。
6. 首次打开前，在 iPhone 上进入「设置 → 通用 → VPN 与设备管理」（旧版为「描述文件与设备管理」），找到该 Apple ID 对应的开发者证书，点「信任」。
7. 打开「相册备份」，在照片权限弹窗选「所有照片」。有限权限会提示覆盖不全（AC-12），这是设计内行为。
8. 在 Onboarding 页填写 NAS 地址与一次性配对码。配对码来自服务端启动日志（`PAIR_CODE` 留空时随机生成 6 位，5 分钟内单次有效），见 `deploy/README.md`。

---

## 6. 每周重签（免费方案的持续成本）

免费 Apple ID 签名的证书 7 天过期，到期后 App 会打不开。到期前重复第 5 步的签名与覆盖安装即可，约每周一次、每次几分钟。

已知未实测点：覆盖安装同 bundle id 后，iOS 钥匙串里已保存的配对 token 是否保留。若不保留，重签后需在 Onboarding 重新配对一次。这条已列为目标环境验证项。

若不愿每周折腾，可升级为 $99/年 Apple Developer 账号，签名有效期 365 天，见 `docs/decisions/ADR-011.md` 与 `deploy/SIDELOAD-GUIDE.md` 的升级路径说明。上架 App Store 与个人自用定位冲突，不建议。

---

## 7. 常见问题

| 现象 | 处理 |
|---|---|
| Actions 报 `Scheme BaBe not found` | 确认 `xcshareddata/xcschemes/BaBe.xcscheme` 已提交；本地执行 `xcodebuild -list -project ios/PhotoBackup.xcodeproj` 应能看到 BaBe |
| Actions 归档报签名错误 | 工作流已设 `CODE_SIGNING_ALLOWED=NO` 等四项；不要改成需要证书的配置 |
| 爱思助手签名失败 | 检查 Apple ID 双重认证验证码、设备 UDID 是否被读取、网络是否能访问 Apple 服务 |
| 安装后闪退或打不开 | 检查证书是否已信任、iOS 版本不低于 16、是否用了未签名的原始 IPA |
| App 用几天后打不开 | 免费签名 7 天到期，按第 6 节重签 |
| 提示「最多可安装 3 个 App」 | 免费 Apple ID 的限制，删除其他侧载应用或改用开发者账号 |

---

## 8. 环境边界声明（如实记录）

本指引与工作流是在 Windows 本机编写的资产，**以下均未在本环境实测**：

1. GitHub Actions macOS runner 上的 `xcodebuild test` 与 `archive` 能否一次通过（含 43 个 Swift 文件的真实编译、iOS 16 部署目标、SwiftUI/Photos framework API 正确性）。
2. 未签名 IPA 在爱思助手中的签名与安装流程、证书信任、双重认证交互。
3. 7 天到期表现、覆盖安装后 Keychain token 是否保留。
4. App 在真机上的 Onboarding 配对、照片权限、备份与还原全流程。

云编译跑出结果后，按「步骤名 + 完整输出 + 失败文件/行号」回传，用于区分工程配置问题与真实编译缺陷。本环境内做过的静态核对（scheme 与 pbxproj 的 target ID 对齐、workflow YAML 结构、路径一致性）不等于编译通过。
