# OPEN-DECISIONS - 悬而未决登记册

> 项目：个人 iPhone 相册备份系统
> 规则：只追加 + 就地关闭（OPEN → RESOLVED 补 Resolution 字段）

## 决策汇总

| 决策项 | 状态 | 结论 |
|--------|------|------|
| W5 App 签名方案 | RESOLVED | 免费 Apple ID 侧载（用户 2026-12-19 拍板） |

---

## 决策记录

### W5 - App 签名分发方案

- **Date**: 2026-12-19
- **Source**: Phase 1 架构调研（不可行警告 W5）
- **Open Item**: 个人自用 App 如何签名分发到 iPhone
- **Related Constraints**: 不上架 App Store（与个人自用定位冲突）；免费 Apple ID 侧载 7 天过期、最多 3 App、需每周重签；$99/年开发者账号 365 天有效
- **Current Leaning**: 架构师原推荐付费开发者账号（省心）；用户最终选择免费侧载
- **Blocked By**: 用户拍板（已解除）
- **Resolves When**: 用户确认签名方案（2026-12-19 已确认）
- **Status**: RESOLVED
- **Resolution**: 用户选择**免费 Apple ID 侧载**，0 成本，接受 7 天过期 + 每周重签 + 最多 3 App 的限制。影响：Spec 与交付文档需附一份"侧载与每周重签操作指引"，降低长期维护成本；MVP 不做 App Store 上架。若后续用户嫌重签麻烦，可在本登记册追加新决策升级为付费账号（slug: waiting-on-external-condition）。
