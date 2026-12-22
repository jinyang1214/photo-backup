# -*- coding: utf-8 -*-
"""BaBe 相册备份 App —— 版本迭代记录表生成脚本"""
try:
    import openpyxl
except ImportError:
    import subprocess, sys
    subprocess.check_call([sys.executable, "-m", "pip", "install", "--quiet", "openpyxl>=3.1.0"])
    import openpyxl

from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from openpyxl.formatting.rule import FormulaRule
from datetime import datetime

OUTPUT = "c:/Users/Administrator/WorkBuddy/spaces/2026_12_19_14-42-28/BaBe版本记录表.xlsx"


def xl_color(css_hex: str) -> str:
    value = css_hex.removeprefix("#").upper()
    if len(value) != 6:
        raise ValueError(f"Expected #RRGGBB, got: {css_hex}")
    return "FF" + value


XL_HEADER_BG = xl_color("#4472C4")
XL_HEADER_FG = xl_color("#FFFFFF")
XL_BORDER = xl_color("#BFBFBF")
XL_TITLE_BG = xl_color("#2F5597")
XL_TITLE_FG = xl_color("#FFFFFF")
XL_LIGHT = xl_color("#D9E2F3")
XL_GREEN_BG = xl_color("#C6EFCE"); XL_GREEN_FG = xl_color("#006100")
XL_RED_BG = xl_color("#FFC7CE");   XL_RED_FG = xl_color("#9C0006")
XL_BLUE_BG = xl_color("#DDEBF7");  XL_BLUE_FG = xl_color("#1F4E79")
XL_GRAY_BG = xl_color("#F2F2F2");  XL_GRAY_FG = xl_color("#595959")

thin = Side(style="thin", color=XL_BORDER)
BORDER = Border(left=thin, right=thin, top=thin, bottom=thin)
FONT = "Microsoft YaHei"

wb = Workbook()
wb.properties.title = "BaBe 相册备份 App 版本迭代记录表"

# ============================================================
# Sheet 1: 版本记录（表头第1行，数据第2行起，共36行）
# ============================================================
ws = wb.active
ws.title = "版本记录"

headers = ["序号", "版本", "Build", "日期", "类型", "迭代内容", "IPA大小(字节)", "云编译Run", "备注"]
for col, name in enumerate(headers, start=1):
    c = ws.cell(row=1, column=col, value=name)
    c.font = Font(name=FONT, bold=True, size=11, color=XL_HEADER_FG)
    c.fill = PatternFill("solid", fgColor=XL_HEADER_BG)
    c.alignment = Alignment(horizontal="center", vertical="center")
    c.border = BORDER
ws.row_dimensions[1].height = 24

# 数据：(版本, build, datetime, 类型, 内容, IPA字节, Run, 备注)
rows = [
    ("开发期", None, datetime(2026,12,19,22,32), "构建配置",
     "初始提交：搭建 iPhone 相册备份基础框架，实现原图 / 实况 / 视频 / EXIF 零丢失上传", None, "", ""),
    ("开发期", None, datetime(2026,12,19,22,49), "构建配置",
     "CI 云编译链路搭建：切换 macos-15(Xcode16)、PRODUCT_NAME 宏加引号、修正 36 个源文件路径、添加 AppIcon、Assets.xcassets 路径、Swift 6 并发与 API 签名修复", None, "", "多次构建修复，为后续所有版本打通免电脑云编译"),
    ("开发期", None, datetime(2026,12,20,3,25), "问题修复",
     "配对后界面不切换 & 配对失败误判为登录失效", None, "run 50529580545", ""),
    ("开发期", None, datetime(2026,12,20,4,12), "问题修复",
     "配对页 ViewModel 跨重绘保持 & 配对失败中文提示", None, "run 50534314651", ""),
    ("开发期", None, datetime(2026,12,20,4,18), "问题修复",
     "Photos 回调多次触发 continuation 二次 resume 闪退", None, "run 50535286772", ""),
    ("开发期", None, datetime(2026,12,20,4,20), "问题修复",
     "requestLivePhoto 使用 PHLivePhotoRequestOptions", None, "", ""),
    ("开发期", None, datetime(2026,12,20,4,31), "新功能",
     "相簿封面显示真实缩略图并可进入相簿详情", None, "", ""),
    ("开发期", None, datetime(2026,12,20,4,43), "新功能",
     "首页改为「本机 / 云空间」双空间，按月份卡片 + 按相册视图", None, "run 50537467876", ""),
    ("开发期", None, datetime(2026,12,20,4,57), "问题修复",
     "普通照片详情页显示大图而非占位块", None, "", ""),
    ("开发期", None, datetime(2026,12,20,5,6), "问题修复",
     "首页月份卡片改为居中裁切 1:1 正方形封面", 700903, "run 50539775094", ""),
    ("开发期", None, datetime(2026,12,20,5,12), "问题修复",
     "月份卡片写死 1:1 固定尺寸，封面居中裁切不受横竖图影响", 702417, "run 50540505299", ""),
    ("1.0.1", 2, datetime(2026,12,20,5,27), "新功能",
     "版本号升 1.0.1(2)，设置页显示构建版本便于确认新包", 703022, "run 50541844395", "首个正式版本"),
    ("1.0.2", 3, datetime(2026,12,20,5,35), "问题修复",
     "详情页网格固定三列一排，每格写死 1:1 方形居中裁切", 702046, "run 49", ""),
    ("1.0.3", 4, datetime(2026,12,20,13,45), "新功能",
     "详情页改全屏看图、左右滑动切图；校验 / EXIF / 资源清单收进底部文件信息面板", 731078, "run 50", ""),
    ("1.0.4", 5, datetime(2026,12,20,13,56), "问题修复",
     "全部媒体统一自建左右滑动手势层，解决实况 / 视频 / 部分图片滑不动", 742036, "run 51", ""),
    ("1.0.5", 6, datetime(2026,12,20,14,19), "新功能",
     "全屏看图可滑 + 删除照片（本机相册 / 云端）+ 本机未备份照片也进全屏 + 云空间 tab 修复", 768378, "run 52", ""),
    ("1.0.6", 7, datetime(2026,12,20,14,44), "问题修复",
     "本机 / 云空间标签固定顶部、原生按钮大命中区 + GeometryReader 实测宽度修复卡片尺寸错乱重叠", 777002, "run 53", ""),
    ("1.0.7", 8, datetime(2026,12,20,15,1), "问题修复",
     "重新配对沿用同一设备 ID，避免配对后看不到历史备份", 777446, "run 54", ""),
    ("1.1.0", 9, datetime(2026,12,20,15,21), "新功能",
     "看图页改 iOS 相册风格（白底工具条 / 标题胶囊 / 胶片条 / 底部悬浮工具栏，点图切黑底沉浸）", 848561, "run 56", "run55 失败：ViewerChrome 缺 isDeleting 参数"),
    ("1.1.1", 10, datetime(2026,12,20,15,52), "问题修复",
     "看图页布局对齐 iOS 相册：工具条避开双安全区、胶囊改浅灰、照片不被胶片条压住", 852335, "run 57", ""),
    ("1.1.2", 11, datetime(2026,12,20,16,15), "问题修复",
     "中断上传可续传完成（dedup 仅 ready 跳过、2MB 分片 + 超时 600s + 失败重试对齐 HEAD）", 853730, "run 58", "解决备份 9/11 卡住"),
    ("1.1.3", 12, datetime(2026,12,20,16,40), "问题修复",
     "分片改 32KB 并强化断线续传，定位 Tailscale DERP 中继慢 + 断连根因", None, "run 59", ""),
    ("1.1.4", 13, datetime(2026,12,20,17,4), "性能优化",
     "局域网直连加速：/health 公告 LAN 地址，同 Wi-Fi 自动切直连，不可达回退 Tailscale", 866368, "run 60", ""),
    ("1.2.0", 14, datetime(2026,12,20,17,27), "新功能",
     "备用云端局域网双活（App 双写）：可配对第二台电脑为备机，每张照片同时写主机 + 备机", 890157, "run 61", "Git Data API 单提交推送（github.com 443 不通）"),
    ("1.3.0", 15, datetime(2026,12,20,18,25), "新功能",
     "照片写入位置可选：仅备机（家中电脑）/ 主机 + 备机双写 / 仅主机（公司电脑）", 905398, "run 62", ""),
    ("1.4.0", 16, datetime(2026,12,20,18,48), "新功能",
     "备份页显示实时上传速度与本次已传流量（约每 0.5s 平滑，去重跳过不计）", 917262, "run 64", "run63 失败：TimelineView 与首页视图重名"),
    ("1.5.0", 17, datetime(2026,12,20,19,4), "问题修复",
     "四项修复：云空间查看已删本地照片 / 暂停真正挂起 / 下滑返回 / 本机缓存与云端容量分开显示", 940978, "run 65", ""),
    ("1.6.0", 18, datetime(2026,12,20,19,27), "新功能",
     "照片网格多选：长按进入，云空间批量下载 / 删除、本机批量备份 / 删除，顶部全选 + 底部批量操作栏", 1000972, "run 66", ""),
    ("1.6.1", 19, datetime(2026,12,20,19,35), "新功能",
     "云空间缩略图兜底：本机已删照片从云端下载原图生成 640px 缩略图并缓存（网格 / 胶片条 / 月份卡片 / 封面）", 1020928, "run 68", "run67 失败：SwiftUI 类型推断歧义"),
    ("1.6.2", 20, datetime(2026,12,20,19,50), "问题修复",
     "云空间按 nextCursor 循环翻页取全（服务端每页 200 条导致 455 张只显示 200 张）", 1021811, "run 69", ""),
    ("1.7.0", 21, datetime(2026,12,20,20,9), "新功能",
     "备份页移除任务队列长列表，新增「备份 / 下载记录」与实时进度；底部移除重复的相簿标签", 1049646, "run 70", ""),
    ("1.7.1", 22, datetime(2026,12,20,20,21), "问题修复",
     "下载到相册失败：按文件头识别真实格式改后缀、显式指定 UTI、相册写入串行化、错误信息带域名 + 错误码", 1058330, "run 71", ""),
    ("1.8.0", 23, datetime(2026,12,20,21,56), "新功能",
     "清理设备 + 相似图：照片页清理中心，四分类分组 + 保留最近 30 天 + 一键释放；dHash 感知哈希聚类逐张勾选，只清理云端 ready 的本机原片", 1207490, "run 84/85", "run76-83 失败：误重新生成 pbxproj 致结构错误；云空间文件标签页未做"),
    ("1.8.1", 24, datetime(2026,12,20,23,0), "新功能",
     "清理设备分组可点开逐张选择：缩略图行进组内网格、逐张勾选释放、全选、结果提示，返回后自动刷新候选", 1237302, "run 86", ""),
    ("1.8.2", 25, datetime(2026,12,20,23,42), "性能优化",
     "上传分片按链路自适应：局域网直连 512KB（减少 HTTP 往返）、Tailscale 中继保持 32KB（断线续传）", 1236986, "run 90/91", "run87-89 失败：@MainActor 隔离方法误用"),
    ("1.8.3", 26, datetime(2026,12,20,23,59), "性能优化",
     "备份并发张数可调（1/2/3/4 默认 2）：worker pool + 锁取号器，状态收敛 MainActor，1 张档等同串行", 1245620, "run 93", "run92 失败：非隔离闭包改 MainActor 属性"),
    ("1.8.4", 27, datetime(2026,12,21,0,56), "新功能",
     "清理设备缩略图可点开全屏大图（左右滑动/长按/工具栏入口）；后台自动备份（BGProcessingTask + UIKit 后台任务续跑）与灵动岛实时进度（ActivityKit 本地更新，无需 APNs）；设置页新增双开关", 1290374, "50653835442", "后台启动的备份受系统限制无法新建灵动岛，前台启动后切后台可持续更新"),
    ("1.8.5", 28, datetime(2026,12,21,1,18), "问题修复",
     "灵动岛不显示修复：新增 WidgetKit 实时活动扩展（ActivityConfiguration 提供灵动岛/锁屏界面并嵌入 App），主 App 与扩展共用 BackupLiveAttributes；设置页显示实时活动最近状态便于真机自检；备份上传链路未改", 1324537, "50655551892", "run 50655411294 失败：dynamicIsland 闭包含 let 语句需显式 return DynamicIsland"),
    ("1.8.6", 29, datetime(2026,12,21,1,31), "问题修复",
     "后台备份中途停止修复：锁屏后用静音音频保活继续传（新增「锁屏后继续备份」开关，完成/暂停即停）；系统收回后台时间改为优雅暂停并保留进度，回前台自动续传；BGProcessingTask 优先接管主备份器被暂停的同一轮，避免重复上传；备份页去掉过期文案，记录显示暂停说明", 1337540, "50656945878", ""),
    ("1.8.7", 30, datetime(2026,12,21,15,15), "问题修复",
     "云空间看不到迁移照片修复：云空间列表请求整包过大或翻页被 .task/.refreshable 取消即整页为空/只显示第一页并报 cancelled；分页拉取改用 detached 请求不受视图任务取消影响，cancelled 不再弹「同步失败」；配套将公司主机分页调为每页 50 条（PAGE_SIZE=50），按游标自动翻完 47 页取回全部 2347 张", 1337908, "50749650539", "数据无损，属客户端拉取与主机分页配置问题"),
    ("1.8.8", 31, datetime(2026,12,21,20,55), "问题修复",
     "云空间停在 50 张修复（逐请求抓包定位）：每次刷新有多个 loadAssets(reset:true) 并发（启动/下拉/切页），各自从第一页重拉并互相覆盖，列表被打回 50 张；改为单飞+序号，翻页循环整体放进独立任务按 nextCursor 翻完 47 页，旧任务晚到不覆盖，bootstrap 已有清单不再重置；云封面/网格原图下载限并发 2，避免占满上行拖慢翻页；每页独立 JSONDecoder", 1344309, "50804091527", "数据无损，纯客户端清单加载并发与封面下载并发问题"),
    ("1.8.9", 32, datetime(2026,12,22,9,35), "性能优化",
     "服务端新增 GET /assets/:assetId/thumbnail（只读预生成640px JPEG，按sha命名、设备归属校验、长缓存）；离线生成1808张小图约109MB；客户端网格/看图优先取约15KB小图秒开，原图后台下载校验后替换，旧服务端自动回退；新增 build-server.yml 云编译 Windows 服务端", 1346625, "50944340590/50944340535", "不改上传/原图/备份底层逻辑"),
    ("1.9.0", 33, datetime(2026,12,22,10,56), "界面优化",
     "UI 布局美化：新增 DSRadius/DSSpacing 布局 Token 与 dsCard/dsIconChip 统一卡片样式；首页本机/云空间改 iOS 分段控件（保留点击兜底手势）、按时间/按相册去分隔符、相簿行加卡片承托、月份卡加描边；备份页新增可视化进度条与统计卡容器；状态条/空态/横幅/引导页/清理页图标容器化统一视觉；全部走系统语义色、跟随深浅色，功能/数据/上传链路未改", 1375777, "50959438395", "纯视觉层改动，不动任何状态/网络/数据流"),
    ("1.9.1", 34, datetime(2026,12,22,11,46), "界面优化",
     "首页按时间视图从2列月份卡片改为 iOS 图库风格3列照片流：复用已有 LocalPhotoGridView/CloudAssetGrid（点开全屏看图、长按多选、批量备份/下载/删除），照片铺满整屏；按时间/按相册切换并入顶部固定栏与本机/云空间同排；标题改『图库』；保留有限权限提示、空态、骨架屏、下拉刷新与全部 toolbar 入口。底部tab/空间切换点击兜底手势/看图与上传底层逻辑均未改", 1354270, "50967627192", "只改首页布局与顶部栏，数据流/上传/看图底层未动"),
    ("1.9.2", 35, datetime(2026,12,22,12,5), "功能优化",
     "按相册参照 iOS 设备相册标准重做：本机新增 SystemAlbumLoader 读取系统真实相册（全部照片/最近保存/个人收藏/微信/小红书/抖音/相机等智能相册+用户相册，PHAssetCollection 只读元数据）；云空间保留原4分类；两边统一改3列方形封面卡片（1张大图/2x2拼贴+数量+名称压渐变）；点进相册复用 LocalPhotoGridView 看图/多选/备份，新增 SystemAlbumDetailView。系统相册在后台线程读取回主线程刷新；不解码图像、不改上传/备份/看图底层。注：云空间无相册归属信息，按系统相册分类仅本机可用", 1373849, "50969781426", "新增系统相册只读能力，不动上传/备份/看图底层"),
    ("1.9.3", 36, datetime(2026,12,22,13,40), "备份提速",
     "备份提速·服务端对账增量：服务端新增 POST /api/v1/backup/plan 与 assets.fingerprint 列（DB 迁移 v2），按 assetId+本地指纹(修改时间/尺寸/时长/类型)+资源类型返回缺哪些必需资源、判 skip/upload、检测 ready 但 blob 丢失、指纹变化判重传；旧资产首次对账回填指纹(单事务)。客户端 BackupCoordinator 先对账再只导出/只上传缺失资源：主机/备机分别对账(双写各自差集)、资源级差集导出(如只补 pairedVideo)、导出已算 SHA-256 直接复用(去掉重复整文件哈希)、并发默认 2→4；登记时写指纹、内容变更时覆盖旧资源；对账失败自动回退旧全量流程；新增对账提示「待上传N张/全部已备份」与记录总数校正。IncrementalSyncService 接入：备份成功落盘 photos 持久化变更令牌，后台自动备份无新增/修改直接跳过不连网。上传协议/tus/校验/还原/备份零丢失语义未改，全部既有 Go 测试通过", 1401705, "50983580360/50982316091", "服务端+客户端协同，仅增量对账与传输层优化，不动上传协议/校验/还原"),
    ("1.9.4", 37, datetime(2026,12,22,14,45), "界面优化",
     "按时间视图改回参考「一刻相册」的年月卡片：年份分组标题 + 2 列 1:1 方形月份卡片（封面大图居中裁切、底部渐变、左下角张数大号数字+月份名、圆角 16），点卡片进入该月照片网格（MonthDetailView：看图/长按多选/批量备份不变）；云空间加载骨架同步为同构卡片形；顶部栏（状态条/本机云空间/按时间按相册）、按相册系统相册卡片、底部 tab、数据流与上传/看图底层均未改", 1418107, "50993567599", "只改首页按时间的展示样式，数据流/上传/看图底层未动"),
    ("1.9.5", 38, datetime(2026,12,22,16,20), "家庭共享库",
     "家庭共享库（两台手机各自上传、可互看互下、按人区分）：服务端默认 SHARED_LIBRARY=1（可 0 关闭回严格隔离）；/assets 列表返回全部已配对设备资产并联查 devices.name 带 ownerName；详情/资源/缩略图/原图下载允许同服务端设备互读；上传/登记/完成/删除/对账仍严格按 device_id 归属（删他人 403）、/stats 仍只统计本机备份进度。客户端云空间顶部新增上传者筛选胶囊「全部/我/对方」（多设备时出现），按月卡片/月内网格/云相册分类与详情同步过滤；云网格缩略图左下角加「我/对方/设备名」归属角标；看图页对非本人上传的云照片隐藏删除并只读可下载；批量删除自动跳过对方照片。iOS 拿不到自定义设备名（默认都叫 iPhone）时对方自动显示为「对方」", 1441173, "51018635022/51008742636", "服务端+客户端协同；家庭共享读取，写操作仍限本人"),
]

DATA_START = 2
for i, (ver, build, dt, typ, content, ipa, run, note) in enumerate(rows):
    r = DATA_START + i
    vals = [i + 1, ver, build, dt, typ, content, ipa, run, note]
    for col, v in enumerate(vals, start=1):
        c = ws.cell(row=r, column=col, value=v)
        c.font = Font(name=FONT, size=10)
        c.border = BORDER
        if col in (1, 2, 3, 5, 8):
            c.alignment = Alignment(horizontal="center", vertical="center")
        elif col in (6, 9):
            c.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)
        elif col == 7:
            c.alignment = Alignment(horizontal="right", vertical="center")
            c.number_format = "#,##0"
        else:
            c.alignment = Alignment(horizontal="center", vertical="center")
    ws.cell(row=r, column=4).number_format = "yyyy-mm-dd hh:mm"
    # 斑马纹浅底
    if i % 2 == 1:
        for col in range(1, 10):
            ws.cell(row=r, column=col).fill = PatternFill("solid", fgColor=xl_color("#FAFAFA"))

DATA_END = DATA_START + len(rows) - 1  # 37

# 条件格式：类型列按类别着色
type_rules = [
    ("新功能", XL_GREEN_BG, XL_GREEN_FG),
    ("问题修复", XL_RED_BG, XL_RED_FG),
    ("性能优化", XL_BLUE_BG, XL_BLUE_FG),
    ("构建配置", XL_GRAY_BG, XL_GRAY_FG),
]
for label, bg, fg in type_rules:
    ws.conditional_formatting.add(
        f"E{DATA_START}:E{DATA_END}",
        FormulaRule(formula=[f'$E{DATA_START}="{label}"'],
                    fill=PatternFill("solid", fgColor=bg),
                    font=Font(name=FONT, size=10, color=fg, bold=True))
    )

widths = {"A": 6, "B": 10, "C": 8, "D": 18, "E": 11, "F": 62, "G": 16, "H": 16, "I": 40}
for col, w in widths.items():
    ws.column_dimensions[col].width = w

ws.freeze_panes = "C2"
ws.auto_filter.ref = f"A1:I{DATA_END}"

# ============================================================
# Sheet 2: 说明（字段释义 + 统计）
# ============================================================
s = wb.create_sheet("说明")

def title_bar(row, text):
    s.merge_cells(start_row=row, start_column=1, end_row=row, end_column=2)
    c = s.cell(row=row, column=1, value=text)
    c.font = Font(name=FONT, bold=True, size=12, color=XL_TITLE_FG)
    c.fill = PatternFill("solid", fgColor=XL_TITLE_BG)
    c.alignment = Alignment(horizontal="left", vertical="center")

def head(row, a, b):
    for col, v in ((1, a), (2, b)):
        c = s.cell(row=row, column=col, value=v)
        c.font = Font(name=FONT, bold=True, size=10, color=XL_HEADER_FG)
        c.fill = PatternFill("solid", fgColor=XL_HEADER_BG)
        c.alignment = Alignment(horizontal="center", vertical="center")
        c.border = BORDER

title_bar(1, "BaBe 相册备份 App —— 版本记录表说明")
head(2, "字段", "说明")
field_rows = [
    ("序号", "自增序号，按迭代时间先后排列"),
    ("版本", "正式版本号；「开发期」为首个正式版发布前的基础搭建与修复阶段"),
    ("Build", "构建号，与 IPA 内 CFBundleVersion 一致；开发期无独立构建号"),
    ("日期", "迭代发生时间（本地时间，GMT+8）"),
    ("类型", "新功能 / 问题修复 / 性能优化 / 构建配置"),
    ("迭代内容", "本次迭代的主要改动摘要"),
    ("IPA大小(字节)", "该版本发布的未签名 IPA 文件大小；部分开发期迭代无单独发布记录"),
    ("云编译Run", "GitHub Actions 云编译运行编号；runXX 为简写，505XXXXX 为完整 run id"),
    ("备注", "关键构建失败原因、推送方式等补充说明"),
]
for i, (a, b) in enumerate(field_rows):
    r = 3 + i
    ca = s.cell(row=r, column=1, value=a)
    cb = s.cell(row=r, column=2, value=b)
    ca.font = Font(name=FONT, size=10, bold=True)
    cb.font = Font(name=FONT, size=10)
    ca.fill = PatternFill("solid", fgColor=XL_LIGHT)
    ca.alignment = Alignment(horizontal="center", vertical="center")
    cb.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)
    ca.border = BORDER; cb.border = BORDER

stat_title = 3 + len(field_rows) + 1  # 13
title_bar(stat_title, "统计概览（公式联动「版本记录」表）")
head(stat_title + 1, "指标", "数值")
stats = [
    ("迭代总次数", f"=COUNTA('版本记录'!A{DATA_START}:A{DATA_END})"),
    ("正式版本数", f"=COUNT('版本记录'!C{DATA_START}:C{DATA_END})"),
    ("新功能迭代", f'=COUNTIF(\'版本记录\'!E{DATA_START}:E{DATA_END},"新功能")'),
    ("问题修复迭代", f'=COUNTIF(\'版本记录\'!E{DATA_START}:E{DATA_END},"问题修复")'),
    ("性能优化迭代", f'=COUNTIF(\'版本记录\'!E{DATA_START}:E{DATA_END},"性能优化")'),
    ("构建配置迭代", f'=COUNTIF(\'版本记录\'!E{DATA_START}:E{DATA_END},"构建配置")'),
]
for i, (a, f) in enumerate(stats):
    r = stat_title + 2 + i
    ca = s.cell(row=r, column=1, value=a)
    cb = s.cell(row=r, column=2, value=f)
    ca.font = Font(name=FONT, size=10, bold=True)
    cb.font = Font(name=FONT, size=10, bold=True)
    ca.fill = PatternFill("solid", fgColor=XL_LIGHT)
    ca.alignment = Alignment(horizontal="center", vertical="center")
    cb.alignment = Alignment(horizontal="center", vertical="center")
    ca.border = BORDER; cb.border = BORDER

src = stat_title + 2 + len(stats) + 1
title_bar(src, "数据来源与说明")
notes = [
    ("数据来源", "git 提交历史（共 77 次提交，已合并重复推送）+ 项目工作日志（2026-12-19、2026-12-20、2026-12-21）"),
    ("时间跨度", "2026-12-19 22:32 至 2026-12-22 09:35（首个正式版 1.0.1 至最新 1.8.9）"),
    ("安装地址", "https://github.com/jinyang1214/photo-backup/releases/download/ipa-latest/BaBe-unsigned.ipa"),
    ("版本演进", "1.0.1(2) → 1.8.9(32)，共 32 个正式版本"),
]
for i, (a, b) in enumerate(notes):
    r = src + 1 + i
    ca = s.cell(row=r, column=1, value=a)
    cb = s.cell(row=r, column=2, value=b)
    ca.font = Font(name=FONT, size=10, bold=True)
    cb.font = Font(name=FONT, size=10)
    ca.fill = PatternFill("solid", fgColor=XL_LIGHT)
    ca.alignment = Alignment(horizontal="center", vertical="center")
    cb.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)
    ca.border = BORDER; cb.border = BORDER

s.column_dimensions["A"].width = 18
s.column_dimensions["B"].width = 78
s.sheet_view.showGridLines = False

wb.save(OUTPUT)
print("saved:", OUTPUT)
print("版本记录数据行:", len(rows), "首行:", DATA_START, "末行:", DATA_END)
