# E2E 测试样本目录

本目录预留给端到端验收所需的二进制样本，例如：

- 带声音的实况照片静态图 `sample.live.heic`
- 配套视频 `sample.live.mov`
- 预录的 SHA-256 / EXIF / contentIdentifier 基准值

**不入库说明**：真实 Live Photo 原件体积大且涉及隐私，不放进版本库。目标环境执行时：

1. 用 iPhone 真机现拍一张带声音、开定位的实况照片；
2. 用 `PHAssetResourceManager` 导出 HEIC + MOV 到本目录（或用团队提供的脱敏样本）；
3. 记录两文件 SHA-256 与配对编号，写入环境变量 `SHA_PHOTO` / `SHA_VIDEO` 供 `verify.sh` 使用；
4. 真机长按验证（AC-01/02）另见 `tests/ios/LivePhotoRoundTripTests.swift`。

`verify.sh` 默认用占位哈希（全 a / 全 b）验证端点契约与状态机；要验证真实零丢失，须注入真实样本哈希并用 tus 客户端上传原始字节。
