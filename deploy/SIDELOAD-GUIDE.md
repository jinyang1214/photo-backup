# 免费 Apple ID 侧载与每周重签指引

依据：docs/decisions/ADR-011.md（用户拍板免费 Apple ID 侧载）、docs/decisions/OPEN-DECISIONS.md（W5 RESOLVED）、ios/README.md 第 3 节与第 5 节、docs/SPEC.md 第 4 节与第 10 节、技术调研不可行警告 W5。

状态：操作指引，不是已完成的侧载记录。全部步骤必须在用户自己的 Mac（Xcode 15+）、USB 线与 iPhone（iOS 16+）上执行。本资产的编写环境是 Windows，没有 Xcode、没有 Mac、没有 iPhone，以下操作一律未实测，不得声称签名成功或真机跑通。

## 1. 已接受的约束

| 约束 | 真实情况 | 应对 |
|---|---|---|
| 签名 7 天过期 | 免费 Apple ID 生成的开发证书与描述文件 7 天失效，过期后 App 无法启动 | 每周固定时间重签一次，见第 3 节 |
| 最多 3 个 App | 同一免费 Apple ID 同时最多 3 个侧载 App 的描述文件 | 固定使用同一个 Bundle Identifier，不要反复改名占名额 |
| 需要电脑 | 重签需 Mac + Xcode + USB 连真机 | 与 NAS 服务端无关，NAS 数据不会因签名过期丢失 |
| 不上架 App Store | 与个人自用、私密备份定位冲突，且需审核 | 保持侧载，代码无需改动 |
| 局域网明文 HTTP | 当前 NAS 端未落 HTTPS 反代，外网靠 Tailscale 加密 | 见 deploy/README.md 第 2 节与第 7 节安全维度补救项 |

成本口径：此项分发方案为 0 元，代价是每周约 10 分钟人工重签。对照知识库 cost-models/development-costs.md 的隐性成本项「App Store 开发者 99 美元/年」，本方案已归零，用户在 ADR-011 明确接受该取舍。

## 2. 首次侧载（在 Mac + Xcode + iPhone 上执行）

1. Xcode > Settings > Accounts，用你自己的 Apple ID 登录（免费账号即可，不需要加入 Apple Developer Program）。登录后 Accounts 里会出现一个 Personal Team。
2. 用 Xcode 打开仓库里的 `ios/PhotoBackup.xcodeproj`。若此前增删了 Swift 文件，先在 `ios/` 下执行 `python3 Tools/generate_xcodeproj.py` 同步工程文件。
3. 选中 Target `PhotoBackup`，scheme 选 `BaBe`（模块名与 `tests/ios` 的契约一致，显示名为「相册备份」），Deployment Target 确认 iOS 16+。
4. Target > Signing & Capabilities：
   - Team 选你的 Personal Team。
   - Bundle Identifier 保持默认 `com.personal.photobackup`；若与已有 App 冲突，改成你自己的唯一值（例如加姓名缩写），改完后续每次重签都必须用同一个值。
   - 勾选 Automatically manage signing。
   - 不要额外添加 Push Notifications、Sign in with Apple 等 capability，免费账号不支持，且本 App 也不需要。Info.plist 只申请照片读取与写入相册权限。
5. USB 连接 iPhone，解锁并信任这台电脑，在 Xcode 的运行目标里选这台真机。模拟器只能验证布局，无法访问真实 Photos 库，零丢失链路必须真机验证。
6. 点 Run 安装并启动。命令行等价方式（需 Xcode 与真机 SDK）：

```bash
cd ios
xcodebuild -project PhotoBackup.xcodeproj -scheme BaBe \
  -sdk iphoneos -configuration Debug \
  -destination 'platform=iOS,id=<你的设备UDID>' \
  -allowProvisioningUpdates build
```

7. 首次打开若 iPhone 提示「不受信任的开发者」：设置 > 通用 > VPN 与设备管理 > 开发者 App，选中你的 Apple ID 并点信任。
8. 首次启动授权照片权限时选「所有照片」。有限照片库只给选中资产，无法覆盖全库（W4、AC-12），App 顶部会提示覆盖不全并提供跳转设置入口。
9. 在 Onboarding 填 NAS 地址与配对码：局域网填 `192.168.1.10:8080` 这类 NAS 局域网地址，外网填 Tailscale 地址或 MagicDNS 主机名；配对码从 NAS 上 `docker compose logs backup` 的 `"msg":"one-time pairing code"` 日志行读取，5 分钟内单次有效。配对成功后 token 一次性返回并存 iOS Keychain，服务端只存其 SHA-256。

侧载完成后按 deploy/README.md 步骤 7 做首次局域网全量备份，并按 ios/README.md 第 5.3 节完成真机零丢失端到端验证（长按实况、GPS 与拍摄时间、中断续传、部分备份态）。这些验证本环境未执行。

## 3. 每周重签（在 Mac + Xcode + iPhone 上执行，到期前完成）

过期表现：到期当天 App 图标仍在但点开提示描述文件已过期或直接闪退，无法启动。NAS 服务与已备份数据不受影响，回家重签后继续用，不需要重新配对（前提是 Bundle Identifier 未变，Keychain 里的 token 得以保留）。

建议固定每周同一时段（例如每周日晚上），在日历里设重复提醒，留一天缓冲，不要等到过期当天。

1. USB 连接 iPhone 与 Mac，解锁并信任电脑。
2. Xcode 打开同一个 `ios/PhotoBackup.xcodeproj`。
3. 确认 Target > Signing & Capabilities 里 Team 仍是同一个 Personal Team、Bundle Identifier 与首次侧载完全一致。这一条是数据不丢的关键：改了 Bundle ID 会被当成新 App，沙盒与 Keychain token 不继承，且会多占一个免费名额。
4. 运行目标选真机，点 Run 覆盖安装。不要先删除 iPhone 上的旧 App。
5. 打开 App 检查设置里 NAS 地址仍在、不需要重新配对；跑一次增量备份确认 token 仍有效。
6. 在 NAS 上跑一次 `VERIFY-DEPLOY.sh` 或看 `/api/v1/stats`，确认服务端与数据完好。

出差或长期不带 Mac 时，iPhone 上的 App 会在 7 天后打不开，但 NAS 上的 blob 与 SQLite 完好，且服务端不需要重签。回家插线重签即可恢复，不构成数据风险。

若觉得每周重签成本过高，按第 5 节升级为付费账号；这是分发层决策，代码与 NAS 部署均无需改动。

## 4. 常见签名错误与处理

| 现象或报错 | 原因 | 处理 |
|---|---|---|
| `Signing for "PhotoBackup" requires a development team` | 未选 Team | Signing & Capabilities 里选 Personal Team |
| `Failed to create provisioning profile` 或 `No profiles for ... were found` | Bundle ID 与已有 App 冲突、网络不通或 Xcode 缓存陈旧 | 换唯一 Bundle ID；确认 Mac 能访问 Apple 服务；Xcode > Settings > Accounts > Download Manual Profiles |
| `The maximum number of apps for free development profiles has been reached` | 免费账号 3 个侧载 App 名额已满 | 删除 iPhone 上不再使用的侧载 App 与对应描述文件；不要靠改 Bundle ID 绕过 |
| `Untrusted Developer` 或「不受信任的开发者」 | iPhone 未信任该开发者证书 | 设置 > 通用 > VPN 与设备管理 > 开发者 App > 信任 |
| `Could not launch` 或设备显示未就绪 | iPhone 锁屏、未信任电脑、设备未注册 | 解锁并信任；Xcode > Window > Devices and Simulators 检查设备状态 |
| `A valid provisioning profile for this executable was not found` | 描述文件 7 天过期 | 按第 3 节重签 |
| `Personal development teams do not support the ... capability` | 误加了付费账号才支持的 capability | 移除该 capability；本 App 只需照片权限声明 |
| 证书或设备注册反复失败 | Mac 与 iPhone 系统时间偏差 | 两端开启日期与时间自动设置后重试 |
| App 能打开但提示照片覆盖不全 | 授权了「有限照片」 | 系统设置 > 照片 > 所有照片，再回 App 重新触发备份 |

## 5. 升级为付费开发者账号的路径

1. 在 developer.apple.com 加入 Apple Developer Program，年费 99 美元，完成身份与付款信息验证，生效通常需等待审核。
2. 同一个 Xcode Apple ID 下会出现付费 Team。Target > Signing & Capabilities 把 Team 从 Personal Team 换成付费 Team，Bundle Identifier 保持不变。
3. 真机 Run 覆盖安装一次即可。付费描述文件有效期 365 天，每周重签流程不再需要，继续使用同一 Keychain token 与同一 NAS 地址。
4. 在 `docs/decisions/OPEN-DECISIONS.md` 按「只追加 + 就地关闭」规则追加一条新决策记录，说明从 ADR-011 的免费侧载升级为付费账号，代码与部署资产无需改动。
5. 仍然不上架 App Store：与个人自用、私密备份工具定位冲突，且会公开暴露工具存在。

## 6. 与部署资产的衔接及未实测项

侧载属分发层，与 `deploy/docker-compose.yml` 的服务端部署相互独立：服务端升级、回滚、备份恢复都不需要重签 App；反之重签也不会改动 NAS 上的 blob 与 SQLite。

本环境未实测：Xcode 打开工程、Personal Team 签名、真机安装、首次信任开发者、照片权限授权、7 天过期表现、每周重签覆盖安装后 Keychain token 是否保留、所有签名错误处置命令的输出、付费账号升级路径。以上必须由用户在自己的 Mac 与 iPhone 上执行并确认。
