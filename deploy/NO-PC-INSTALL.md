# iOS 27 免电脑安装指引（siboot 本机自配对）

适用：iPhone **iOS 27 或更高**（本机已确认 27.3）、**不愿付费**、**手机无法连接电脑**。

目标：把 `BaBe-unsigned.ipa`（相册备份客户端）用你自己的免费 Apple ID 签名并装进 iPhone，全程不用数据线，7 天续签也不用电脑。

依据（均为官方源，2026-12-19 核实）：
- SideInstaller 官网：<https://sideinstaller.net>（明确「Made for iOS 27：iOS 27 or later — Works on its own. No computer at any point.」）
- siboot 官方 README：<https://github.com/FrizzleM/siboot>
- ADR-011（免费 Apple ID 侧载）、`deploy/CLOUD-BUILD-GUIDE.md`

**状态：操作指引，未在本环境实测**（本环境是 Windows，无 iPhone）。所有手机端步骤需你本人执行；凡报错按第 8 节回传具体提示，不要用改代码或弱化断言换绿。

---

## 0. 先纠正一个误解

不是所有步骤都需要手机连电脑。整条链分三段：

| 段 | 在哪做 | 碰手机吗 |
|---|---|---|
| A 编译出 IPA | GitHub Actions 云编译（你在这台 Windows 电脑上操作网页） | ❌ 不碰 |
| B 把 IPA 弄到手机 | Safari 登录 GitHub 下载 / 公开直链 / 网盘 | ❌ 不碰数据线 |
| C 签名安装 | 手机上的 a-Shell + siboot，iPhone 自己给自己配对 | ❌ 不碰 |

原方案的「爱思助手签名」只出现在 C 段，siboot 把它替换掉了。A、B 照旧。

---

## 1. 前置清单

手机端（App Store 安装，均为免费 App）：

- [ ] **a-Shell** 或 **a-Shell mini**（siboot 的运行环境，命令必须在这里粘贴；装到别处无效）
- [ ] **WireGuard**（用于 siboot 的 Loopback 回环隧道；LocalDevVPN 已从 App Store 下架，已装者仍可用）
- [ ] 系统 **iOS 27+**，且已连 **Wi-Fi**（首次配对必须 Wi-Fi，蜂窝数据不行）
- [ ] 已开启 **开发者模式**（设置 → 隐私与安全性 → 开发者模式；找不到入口时先启动 siboot 等配对，入口会出现）
- [ ] 允许 **a-Shell 的本地网络权限**（设置 → 隐私与安全性 → 本地网络 → a-Shell）

账号：

- [ ] 一个 Apple ID，**免费账号即可**。强烈建议**单独注册一个专用 Apple ID** 用于签名（siboot 要输入邮箱+密码+验证码，专用号降低主号风险）
- [ ] GitHub 账号（免费即可）

云端：

- [ ] 代码已推到 GitHub 私有仓库，且 `.github/workflows/build-ipa.yml` 已提交
- [ ] 已触发一次云编译，Release 里有 `BaBe-unsigned.ipa`

> 注：a-Shell / WireGuard 在中国区 App Store 的上架状态本环境无法核实。若在国区搜不到，需按规定使用外区 Apple ID 下载（**注意**：苹果自 2026-12-17 收紧换区规则，涉及中国内地的换区新增 90 天等待期，2027-01-21 起限制更严；建议直接注册外区账号，不要频繁切换主号地区）。

---

## 2. 阶段 A：云端编译出 IPA（不碰手机）

在 Windows 电脑的 Git Bash 执行：

```bash
cd C:/Users/Administrator/WorkBuddy/spaces/2026_12_19_14-42-28

git init
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git add .
git commit -m "Initial import: photo backup iOS client and Go server"
git branch -M main
git push -u origin main
```

然后到仓库网页 **Actions → Build unsigned iOS IPA → Run workflow**，`run_tests` 保持 `true`。约 5～15 分钟。

工作流会做两件事：
1. 在 macOS runner 上跑 Xcode 单测并归档出未签名 IPA；
2. 把 IPA 发布为一个 **GitHub Release**（tag `ipa-latest`），供手机下载。

若红灯，把**失败步骤名 + 完整报错**回传，用于区分工程配置问题与真实 Swift 编译错误。不要删代码或弱化断言换绿。

---

## 3. 阶段 B：把 IPA 弄到手机（不插数据线）

三选一，按你的网络环境挑：

### B1 · Safari 登录 GitHub 下载（推荐，仓库保持私有）

1. 手机 Safari 打开 `<仓库地址>/releases/tag/ipa-latest`；
2. 登录 GitHub 账号（私有仓库 Release 需登录，Safari 带 cookie 才能下载）；
3. 点 `BaBe-unsigned.ipa` 下载，iOS 会存到「文件」App 的「下载」目录；
4. 记住位置，阶段 C 里 siboot 会从「文件」选它。

### B2 · 公开直链，siboot 里直接粘贴链接

若 GitHub 在你的网络下不稳定，可把 IPA 放到任意你能访问的 HTTPS 直链（例如另一个公开仓库的 Release、或你自己的对象存储），然后在 siboot 的 IPA 选择界面直接粘贴下载链接——**这种自定义 IPA 不需要 siboot 自己联网去 GitHub 取，能绕开被墙问题**。

安全提醒：IPA 是**未签名**的二进制，里面**不含** NAS 地址、配对码或 token（这些都在首次启动时填），公开它不会泄露你的备份数据；但会暴露"你有这个 App"。介意的话用 B1。

### B3 · 其他设备转移到「文件」

AirDrop（从另一台 iPhone/iPad/Mac）、网盘、微信文件传输助手均可，只要最终 IPA 落在 iPhone 的「文件」App 里。这台 Windows 电脑不参与。

---

## 4. 阶段 C：手机端 siboot 安装（核心，全程无电脑）

### C0 · 配置 WireGuard Loopback

1. 在 iPhone 打开 WireGuard，确认处于 Wi-Fi；
2. siboot 首次运行会提示 **Turn on Loopback**，选 **Save Loopback.conf**，配置存到「文件 → 我的 iPhone → a-Shell → siboot」；也可从 <https://sideinstaller.net/loopback> 下载；
3. 在 WireGuard 点 `+` → **Create from file or archive** → 选 `Loopback.conf`；
4. 打开该隧道的开关（siboot 运行时才需要，平时可关）。

### C1 · 启动 siboot

1. 打开 **a-Shell**（或 a-Shell mini），弹窗问本地网络权限点 **允许**；
2. 把键盘切到**英文输入法**，粘贴下面这一行，回车：

```sh
curl -fsSL https://raw.githubusercontent.com/FrizzleM/siboot/main/ashell/install.sh | sh
```

3. 若 `raw.githubusercontent.com` 打不开，脚本会**自动回退到 jsDelivr** 并对包做 SHA-256 校验，不要手动改地址；
4. 看到 `siboot X.Y is installed` 后，按回车。屏幕出现绿色 `▶ siboot runs in this window` 即表示 **siboot 已成功启动**。

> **关键（已按官方源码 2.4.0 核实，纠正早先说法）：siboot 的界面在 a-Shell 内置网页视图，不在终端。**
> - 安装成功后，siboot 会**自动**调用 `internalbrowser <随机URL>`，在 a-Shell 自身的内置浏览器（web view）里打开页面；终端会同时打印 `▶ siboot runs in this window`。
> - **a-Shell 键盘工具栏上没有"🌐 地球图标"**（工具栏是 `→ 图片 刷新 剪贴板 #+= ↑ ↓ ← →`）；键盘左下角的地球是 iOS 输入法切换键，不是 siboot 入口。**不要找地球图标。**
> - 页面没出现、或想重新打开时：在**同一个 a-Shell 窗口**的终端输入 `siboot` 回车即可。官方 `main.py` 逻辑：若 siboot 已在运行，再输 `siboot` 会调用 `show_page()` 重新打开页面（打印 `siboot is running already.`）。注意：安装**之前**输 `siboot` 没反应是正常的——那时命令还没装；安装**之后**输才有效。
> - 单独输 `internalbrowser`（不带 URL）只会显示 `Usage: internalbrowser url`，打不开任何页面。正确用法是 `internalbrowser <URL>`；siboot 自己会带 URL 调用，无需手动输。
> - 兜底：页面地址存在 `~/Documents/.siboot/running`（格式 `<端口> <32位key>`），若自动打开失败，可在终端执行 `cat ~/.siboot/running` 取到后拼成 `http://127.0.0.1:<端口>/<key>/` 再 `internalbrowser <该URL>`。
> - 浏览器里应出现带 **Install / My apps / Tools / Settings** 标签的 siboot 页面。

**安全红线**：只从 `github.com/FrizzleM/siboot` 和 `sideinstaller.net` 获取。任何群里、网盘里、视频描述里的"安装命令"都可能改过代码偷你的 Apple ID。地址里不是 `FrizzleM/siboot` 就不要粘贴。

### C2 · 本机自配对（这是 iOS 27 的关键，替代数据线）

1. 在 siboot 的 **Install** 页选 **Custom .ipa**，从「文件」选阶段 B 下载的 `BaBe-unsigned.ipa`（或粘贴 B2 的 HTTPS 直链），点安装；
2. siboot 弹出 **Start pairing**，点它；
3. 会出现**画中画（PiP）**保持 a-Shell 在后台运行并显示 6 位配对码——**不要关掉画中画**，否则 iOS 会停掉 a-Shell，配对入口可能消失；
4. 切到 **设置 → 隐私与安全性 → 开发者模式**，拉到底点 **Pair with siboot**；
5. 输入锁屏密码 + 画中画里的 6 位码；
6. 回到 a-Shell，配对完成。

### C3 · 登录 Apple ID 并信任

1. siboot 提示输入 Apple ID 邮箱、密码、双重认证验证码；
2. siboot 只保留 Apple 返回的登录 token，**不保存密码**、无服务器、无统计；
3. 首次装完，到 **设置 → 通用 → VPN 与设备管理** 找到你的 Apple ID，点**信任**。

### C4 · 首次打开与配对NAS

1. 桌面出现「相册备份」图标，打开（若提示需要开发者模式，按第 1 节开启后重启并再次确认）；
2. 照片权限选 **所有照片**（有限权限会覆盖不全，这是设计内行为）；
3. Onboarding 页填 NAS 地址（局域网 `192.168.x.x:8080`，外网填 Tailscale 地址）与一次性配对码；配对码来自服务端启动日志，5 分钟内单次有效，见 `deploy/README.md`。

---

## 5. 7 天续签（免费账号的持续成本，同样不用电脑）

免费 Apple ID 签出的 App 有效期约 **7 天**，到期打不开。续签方式：

1. **手动**：连 Wi-Fi → 打开 WireGuard Loopback → 打开 a-Shell 输入 `siboot` → **My apps** 里点 **Refresh**；
2. **自动**：用内置快捷指令动作 `siboot refresh` 建个人自动化（触发条件选每天固定时间或连充电器），闹钟式跑，不必记 7 天这个日子；
3. 续签期间 a-Shell 需保持前台运行，Loopback 需开启，网络要能访问 Apple 签名服务。

续签只刷新签名，**App 数据（含 Keychain 里的配对 token）保留**——但"覆盖安装后 token 是否保留"仍未实测，若续签后要重新配对，按 C4 再填一次即可。免费账号限制：同时最多 3 个侧载 App（siboot 装的也算）、每周最多 10 个 App ID。

---

## 6. 安全红线（必须遵守）

- **只用官方源**：siboot 仅 `github.com/FrizzleM/siboot`，SideInstaller 仅 `sideinstaller.net`；`sideinstaller.com` 是仿冒站。
- **专用 Apple ID**：不要在主号上折腾签名；验证码只输进 siboot 官方页面。
- **不要把 P12 / 描述文件 / 密码交给陌生签名平台**；本方案不需要任何证书，也不需要付费。
- **开发者模式**会在不用时降低部分系统安全保护，不用侧载 App 时可关闭；关闭后自签 App 会打不开，再打开即可。
- **只读官方公布的仓库与脚本**；本指引不含任何第三方 IPA。

---

## 7. 已知坑与排查

| 现象 | 处理 |
|---|---|
| `raw.githubusercontent.com` 打不开 | 脚本自动回退 jsDelivr；若自定义 IPA 从「文件」选则完全不需要联网下载 |
| 设置里找不到「Pair with siboot」 | 保持 siboot 等待配对状态（画中画别关），入口会出现；确认开发者模式已开 |
| 配对码输进去没反应 | 画中画被关、a-Shell 被系统后台冻结；重开 a-Shell 输入 `siboot` 再试 |
| 键盘工具栏没有地球图标 | 正常，a-Shell 没有这个按钮；键盘左下角地球是输入法切换键，不是入口 |
| 安装前输 `siboot` 没反应、只换行 | 命令尚未安装，属正常；装完后再输 `siboot` 回车即会打开页面 |
| 安装后看不到 siboot 页面 | 在终端输 `siboot` 回车重新打开；或 `cat ~/.siboot/running` 取地址后 `internalbrowser http://127.0.0.1:<端口>/<key>/` |
| 单独输 `internalbrowser` 只显示 `Usage: internalbrowser url` | 该命令必须带 URL；siboot 会自动带 URL 调用，无需手动输 |
| siboot 报 503 / -22410 | Apple 限流或客户端标识问题，等 5～15 分钟再试，不要连着重试 |
| 卡在 **Connect the VPN**，红字 `This iPhone is on mobile data, not Wi-Fi` | 手机走了蜂窝数据，iOS 不接受蜂窝下的 loopback 新连接。连 Wi-Fi（状态栏须有 Wi-Fi 图标）+ 打开 WireGuard 的 Loopback 隧道，再点 Connect the VPN 重试；全程保持 Wi-Fi，别锁屏 |
| `Turn on Loopback` 一直不消失 | WireGuard 隧道没开、不在 Wi-Fi、或别的 App 占了 51820 端口（关掉 SideStore/SideInstaller 再试） |
| 打不开 App / 提示证书过期 | 7 天到期，按第 5 节续签 |
| 提示「不受信任的开发者」 | 到设置 → 通用 → VPN 与设备管理信任你的 Apple ID |
| App 提示照片覆盖不全 | 设置 → 照片 → 所有照片，回 App 重新触发备份 |
| 提示「最多 3 个 App」 | 免费账号限制，删掉不用的侧载 App，不要靠改 Bundle ID 绕过 |

---

## 8. 未实测清单（如实声明）

以下在本环境（Windows，无 iPhone）**无法验证**，必须由你在手机上完成并确认：

1. a-Shell / WireGuard 在中国区 App Store 的可用性；
2. iOS 27.3 本机配对、`Pair with siboot` 流程、WireGuard Loopback 配置；
3. 自定义 IPA 经 siboot 签名安装的完整流程与证书信任；
4. 7 天到期表现、快捷指令自动续签是否成功、续签后 Keychain token 是否保留；
5. App 真机上的照片权限、Onboarding 配对、备份与还原全流程（含 Live Photo 长按还原、视频还原与播放）。

报错请回传：**步骤名 + 完整提示文字 + 手机 iOS 版本 + App Store 下载的 a-Shell/WireGuard 版本**。区分是"工具链问题"还是"App 代码问题"——后者才需要改代码。

---

## 9. 与既有资产的关系

- 本方案**不改动**服务端（`server/`）与 Swift 客户端（``ios/PhotoBackupApp/``）任何一行代码；
- 云编译工作流在原有"归档 + 单测"基础上**只增加一步 Release 发布**，编译与测试步骤原样保留；
- 原 `deploy/CLOUD-BUILD-GUIDE.md` / `deploy/SIDELOAD-GUIDE.md` 的电脑侧路径继续有效，作为本方案失败时的退路；
- 若后续升级 $99/年开发者账号，签名有效期变 365 天，本方案的 siboot 仍可用于首次安装，但无需每周续签。
