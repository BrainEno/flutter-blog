# -*- coding: utf-8 -*-
"""从 review/issues.py + review/REVIEW.md 生成 review/report.html。

单文件、自包含、内联 CSS/JS，不依赖任何外部资源。
"""
import html
import json
import os
import sys
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from issues import ISSUES, BACKLOG, EXISTING  # noqa: E402

REPO_OWNER = "BrainEno"
REPO_NAME = "flutter-blog"
REPO = f"{REPO_OWNER}/{REPO_NAME}"
NEW_ISSUE_BASE = f"https://github.com/{REPO}/issues/new"

REVIEW_MD_PATH = os.path.join(HERE, "REVIEW.md")
OUT_PATH = os.path.join(HERE, "report.html")

MAX_URL = 6000


def e(s):
    return html.escape(str(s), quote=True)


def prefilled_link(title, body, labels):
    params = [("title", title), ("body", body)]
    for lab in labels:
        params.append(("labels", lab))
    qs = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
    return f"{NEW_ISSUE_BASE}?{qs}"


def slim_link(title, labels):
    """只带标题与标签的精简链接：正文靠「复制正文」再粘贴。

    完整预填链接在正文较长时会超过 6000 字符（GitHub 会截断），
    所以对超长条目同时给一个总是可用的精简链接。
    """
    params = [("title", title)]
    for lab in labels:
        params.append(("labels", lab))
    qs = urllib.parse.urlencode(params, quote_via=urllib.parse.quote)
    return f"{NEW_ISSUE_BASE}?{qs}"


def build_issues(issues, prefix):
    out = []
    for it in issues:
        link = prefilled_link(it["title"], it["body"], it["labels"])
        out.append(
            {
                "id": it["id"],
                "title": it["title"],
                "sev": it["sev"],
                "cat": it["cat"],
                "kind": it["kind"],
                "conf": it["conf"],
                "labels": it["labels"],
                "body": it["body"],
                "existing": it.get("existing"),
                "link": link,
                "linkLen": len(link),
                "slim": slim_link(it["title"], it["labels"]),
                "tooLong": len(link) > MAX_URL,
            }
        )
    return out


ALL_ISSUES = build_issues(ISSUES, "F") + build_issues(BACKLOG, "B")

with open(REVIEW_MD_PATH, encoding="utf-8") as fh:
    REVIEW_MD = fh.read()

# ---------------------------------------------------------------- 静态片段

SCORES = [
    ("功能完整度", 8, "读 / 写 / 发 / 评 / 离线 / 编辑台齐备；缺举报屏蔽与真部署验收"),
    ("健壮性", 9, "账号围栏、幂等键、条件写、超时与退避都有一处定义与测试"),
    ("可维护性", 7, "守卫测试齐全，但有 3 组循环依赖、目录命名不一、公共模块无索引"),
    ("可观测性", 8, "无遥测（有意），但有脱敏诊断缓冲与用户主动导出"),
    ("一致性（UI / 代码）", 7, "令牌体系完整，但守卫扫描面有盲区，存量硬编码与原生组件仍在"),
    ("文档健康度", 7, "62 份带状态头、CI 有门禁，但发现 3 处与代码漂移"),
    ("安全与隐私", 9, "单一 launchUrl 门、URL 白名单、安全存储、无密钥入库，未发现高危"),
    ("工程流程", 9, "6 关 CI、85% 覆盖率硬门禁、约 30 道守卫测试、AGENTS.md 合同"),
    ("Agent 友好度", 8, "工程合同 + ADR + 守卫齐备；先例会压过规则，公共模块找不到"),
]

SEV_ORDER = {"P0": 0, "P1": 1, "P2": 2, "P3": 3}

CATS = sorted({i["cat"] for i in ALL_ISSUES})
KINDS = sorted({i["kind"] for i in ALL_ISSUES})

TOP5 = [
    ("F-010", "补齐设计令牌守卫的扫描面", "这是 F-005~F-009 的共同根因：不补扫描面，改完存量还会再长回来。"),
    ("F-017", "修 troubleshooting.md 的失效引用", "它引用的 workflow 文件在仓库全部历史里从未存在过，而这是新人的排障文档。"),
    ("F-008", "把 26 个分页/上限常量收回 AppLimits", "其中「一页多少」已经各自定义了三份，违反 AGENTS.md 自己写下的约定。"),
    ("F-011", "合并标签页与分类页两套平行实现", "标题回退、失败文案、分页判据已经出现分歧。"),
    ("F-019", "把「本机文章库」补进 README 功能表", "已上线、有独立路由、16 个文件，却在两处功能清单里都不存在。"),
]

FOCUS = [
    {
        "id": "focus1",
        "title": "一、代码杂乱、样式与组件不统一",
        "verdict": "整体一致性优秀（颜色 0 处字面量、间距/圆角/字号 0 处字面量、文案 100% 走 ARB），但有三类不一致：共享控件目录一分为二且清单只覆盖其一、75 处原生 Material 行动组件仍在 features、目录与命名有 3 组同义词两种拼法。",
        "sev": "P2",
        "rows": [
            ["业务按钮", "NoWaveButton", "75 处原生（TextButton 55 / FilledButton 8 / OutlinedButton 5 / AlertDialog 7），28 个文件", "不一致", "F-001"],
            ["共享控件目录", "一个家", "core/design/components（24）+ core/common/widgets（9）", "不一致", "F-002"],
            ["共享控件清单", "全部列出", "3 个漏网：language_menu_button / no_wave_wordmark / theme_toggle_button", "不一致", "F-002"],
            ["点击区", "NoWaveSizes.tapTarget", "15 处读令牌 + 2 处字面量 Size(48,48)", "局部", "F-005"],
            ["透明度", "NoWaveOpacity（5 档）", "20 处字面量（7 裸整数 + 13 比例式），其中 4 处数值等于已有令牌；另 1 处 withAlpha(0) 属复位", "不一致", "F-006"],
            ["图标尺寸", "NoWaveIconSize（4 档）", "8 处 Icon(size:) 字面量（5 处等于令牌）+ 3 处 NoWaveAvatar(size:)", "不一致", "F-007"],
            ["分隔线", "NoWaveStroke.hairline", "10 处 Divider(height:1) + 1 处 thickness:1", "局部", "F-009"],
            ["可按压面", "NoWavePressable", "2 处手写 TextButton + 手写焦点洗色", "不一致", "F-004"],
            ["颜色", "AppPalette（14 色）", "0 处十六进制字面量", "一致", "—"],
            ["间距 / 圆角 / 字号", "design_tokens.dart", "0 处字面量（ceiling = 0）", "一致", "—"],
            ["文案", "ARB 双目录（各 1074 键）", "0 处硬编码用户可见文案", "一致", "—"],
            ["目录命名", "—", "usecase/usecases、bloc/blocs、repository/repositories 各 2 种拼法；user 下双 bloc 根", "不一致", "F-003"],
        ],
        "plan": [
            "把 75 处原生组件按文件分 3 批迁移（消息参与者面板 9 → 评论编辑对话框 8 → Notion 导入面板 7 → 其余 25 个），每批同时删掉守卫预算表的对应行。",
            "共享控件目录二选一：或全部并入 core/design/components，或让清单门禁同时扫两个目录（推荐后者，改动小）。",
            "一次性统一目录命名与层级（usecase→usecases、repository→repositories、blocs 拍平、user/bloc 移入 presentation/bloc），并把目录清单写进 AGENTS.md。",
            "抽 NoWaveInlineAction 承载标签/分类标签的可点外壳，接 NoWavePressable 的按压反馈。",
        ],
        "prevent": [
            "令牌守卫的扫描面必须覆盖 Icon(size:)、Size(w,h)、withAlpha()、Divider(thickness:) 等写法（F-010），否则改完还会长回来。",
            "每个新增共享组件必须同时进 docs/design-system.md 的组件表；门禁扫两个目录。",
            "PR 模板加三问：用了 NoWaveButton 吗？文案进 ARB 了吗？新组件进清单了吗？",
        ],
    },
    {
        "id": "focus2",
        "title": "二、硬编码问题",
        "verdict": "颜色、间距、圆角、字号、路由地址、超时这六类已彻底收敛（0 字面量）。剩余约 60 余处集中在「令牌已存在但被绕过」（46 处：withAlpha 20 + Icon 8 + Divider 11 + Size 2 + math.max 1 + Avatar 3）与「配置值散落在 features」（26 处）两类。",
        "sev": "P2",
        "rows": [
            ["Color(0x…)", "14", "全部在 lib/core/theme/app_palette.dart", "一致"],
            ["十六进制颜色字面量", "0", "全仓", "一致"],
            ["Duration(...) 字面量", "5", "4 在 app_durations.dart，1 在守卫白名单", "一致"],
            ["路由地址字面量", "0", "全部走 RoutePaths", "一致"],
            ["URL 字面量", "4", "2 个 CI fixture、1 个注释、1 个 GitHub 链接", "一致"],
            ["withAlpha 字面量", "20", "7 裸整数 + 13 比例式，全部在 lib/features/blog/；另 1 处 withAlpha(0) 是复位、不计入", "需收敛"],
            ["Icon(size:) 字面量", "8", "blog 5、user 3", "需收敛"],
            ["Size(48,48)", "2", "article_tag_label / article_category_label", "需收敛"],
            ["Divider(height/thickness)", "11", "10 处 height:1（9 在 features、1 在 core/common/widgets）+ 1 处 thickness:1", "需收敛"],
            ["NoWaveAvatar(size:) 字面量", "3", "messages 1、user 2", "需收敛"],
            ["lib/features 顶层 const int/double", "27", "blog 20、user 4、messages 3（另 1 个在 lib/core/utils/）", "需收敛"],
        ],
        "plan": [
            "先给令牌守卫补 6 类写法的扫描规则（F-010），再逐条收敛存量——顺序反了会白做。",
            "透明度：55/25/100 换成 NoWaveOpacity 已有令牌；130 / 38 / (0.x*255) 13 处新增 3–4 档语义化令牌。",
            "图标尺寸：18/20 换成 NoWaveIconSize；16/55/60 与头像 40/48 评估是否新增「行内小图标」「头像直径」两档。",
            "26 个分页/上限常量搬到 lib/core/config/app_limits.dart（AGENTS.md 已指定该归宿）；先立冻结预算，只降不升。",
        ],
        "prevent": [
            "AGENTS.md 里写明「守卫只查 5 种写法」，避免 Agent 误以为所有数字都会被拦。",
            "新增上限常量的唯一归宿是 app_limits.dart；新增时长的唯一归宿是 app_durations.dart；这两条已有 CI 守卫（route_paths_guard_test / no_magic_durations_test）。",
            "每个新增令牌都要在 docs/design-system.md 的 token 表里有一行（docs_contract_test 会检查）。",
        ],
    },
    {
        "id": "focus3",
        "title": "三、重复逻辑实现",
        "verdict": "仓库有明确的「先查公共模块」约定，且历史上已收敛过几批重复（9 处空名字兜底、4 份 _dartFiles、12 份 try/catch）。但仍有两类重复没被收敛：同一用户动作的两套平行实现（tag/category），以及同一技术骨架的两个拷贝（两个角标 cubit、Notion 读取器组）。",
        "sev": "P2",
        "rows": [
            ["pages/tag_articles_page.dart (248)", "pages/category_articles_page.dart (260)", "463（占较小文件 77%）", "标题回退、失败文案、失败码", "合并"],
            ["blocs/tag_articles_bloc (152)", "blocs/category_articles_bloc (153)", "179", "寻址方式、失败码", "合并"],
            ["message_unread_badge_cubit", "notification_badge_cubit", "69", "一个是近似值、一个是精确值", "合并 + 修语义"],
            ["editor_tag_selector (88)", "editor_category_selector (197)", "143", "分类侧多加载/失败/重试", "合并视觉部分"],
            ["article_tag_label (96)", "article_category_label (101)", "113", "实心角标 vs 描边 chip", "合并可点外壳"],
            ["notion_csv / source / markdown / zip", "彼此互引", "—", "—", "拆 4 文件环"],
            ["message_repository_impl (501)", "notification_repository_impl", "183", "协议差异大", "保留"],
            ["featured_shelf_page (533)", "taxonomy_admin_page (502)", "619", "页面完全不同", "保留"],
            ["change_email_page", "change_password_page", "523", "字段与校验不同", "保留"],
            ["author_relationships_page", "author_search_page", "248", "分页与空态不同", "保留"],
        ],
        "plan": [
            "F-011：抽 TaxonomyArticlesBloc（抽象寻址方式 + 共享状态机）与 TaxonomyArticlesView（共享视图，标题回退作为参数）。差异显式化，不静默合并。",
            "F-012：抽 AccountScopedCountCubit<T> 到 lib/core/common/cubits/；同时解决「近似值冒充精确值」的语义问题（需要产品决定）。",
            "F-013 / F-014：把 NotionBundle 抽成独立文件，拆掉 4 文件环与 2 文件环。",
            "注意保留：最后 4 组高相似度页面经人工核对后判定为「相似但不该合并」。",
        ],
        "prevent": [
            "建可检索的「公共模块索引」（B-005）——本次三处重复都与「找不到已经有什么」直接相关。",
            "AGENTS.md 的「开发前先查」扩写为「先查索引列出的 10 个公共能力」。",
            "可选：把 14-gram 相似度检测做成报告型 CI 步骤，命中由人工判断（本次即用此法）。",
        ],
    },
    {
        "id": "focus4",
        "title": "四、冗余代码与残留",
        "verdict": "清理很勤：全仓 0 个 TODO/FIXME/HACK，无 build_runner、无 *.g.dart、无 Isar 残留，.gitignore 逐条解释理由，assets-source 明确记录 3 张不进包的图片。仍有 3 处小残留，其中 2 处可安全删除。",
        "sev": "P3",
        "rows": [
            ["AppThemeModePresentation 扩展", "只有测试在用", "可安全删除 / 或改私有", "F-016", "全仓仅 theme_bloc.dart:9 声明 + app_theme_mode_test.dart:29-31 使用"],
            ["2 条未使用的 app_router import", "制造了一条假环", "可安全删除", "F-015", "两个文件都用 RoutePaths；app_router 全部顶层符号逐个核对后无一被用"],
            ["troubleshooting.md 的失效段落", "指向从未存在的文件", "需确认后改写", "F-017", "git log --all --diff-filter=A 证明该 workflow 从未存在"],
            ["belog 包名 / BELOG_* / belog.sqlite", "兼容标识", "不可删", "—", "改了破坏构建或让本机数据变孤儿"],
            ["session_store_migration.dart", "会话令牌迁移垫片", "不可删", "—", "删了老用户掉登录"],
            ["sqlite_nowave_session_store.dart", "迁移来源 + 降级路径", "不可删", "—", "同上"],
            ["legacy_isar_removed 元数据行", "告知老设备 Isar 遗留", "不可删", "—", "一次性导入器已删但老设备文件还在"],
            ["docs/archive/*（2 份）", "有意归档", "不可删", "—", "状态头已标 archived，CI 校验"],
            ["docs/assets-source/*（3 张图 1.3 MiB）", "有意保留的不进包资源", "不可删", "—", "有专门 README 说明"],
        ],
        "plan": [
            "删掉 F-015 的两条 import（零行为变化），F-016 的扩展按产品决定删除或改私有。",
            "F-017 段落改写为指向真实的 .github/workflows/ci.yml 与真实作业名。",
            "不要动「看起来像残留」的那 6 项——它们每一个都有明确的不可删理由。",
        ],
        "prevent": [
            "每月一次「残留巡检」：未使用导出、未使用 import、循环依赖、依赖漏洞、冻结预算的下降情况。",
            "从 flutter analyze --machine 输出里单列 UNUSED_IMPORT 判定为失败（当前只是混在日志里）。",
            "加 SCC 循环依赖检查，存量以冻结清单记账。",
            "给 tool/ 与 scripts/ 的 Python 依赖加漏洞扫描（dependabot 目前只管 Dart）。",
        ],
    },
    {
        "id": "focus5",
        "title": "五、文档堆积、过期与混乱",
        "verdict": "62 份文档、7,368 行，每份带状态头与核对日期，索引覆盖全部，CI 有门禁。三类缺口：路径检查范围太窄（.github/tool/scripts/test/assets 不查）、「活文档」只有 4 份、索引描述与正文打架。",
        "sev": "P2",
        "rows": [
            ["README.md", "仓库入口", "部分过期", "功能表缺「本机文章库」", "补一行（F-019）"],
            ["docs/README.md", "文档索引", "部分过期", "第 64 行「为什么没有导入」与被索引文档矛盾", "改写（F-018）"],
            ["docs/troubleshooting.md", "新人排障", "已过期（局部）", "引用从未存在的 workflow 与 3 个不存在的 job 名", "改写（F-017）"],
            ["docs/features.md", "功能清单详细版", "部分过期", "缺「本机文章库」", "补一段（F-019）"],
            ["docs/design-system.md", "令牌与组件目录", "有效但不全", "9 个 common/widgets 控件漏 3 个", "补 3 行（F-002）"],
            ["docs/architecture.md", "分层与数据流", "有效", "与代码一致", "加公共模块索引（B-005）"],
            ["docs/accessibility.md", "无障碍契约", "有效", "与测试一致", "补真机结果（#365）"],
            ["docs/startup.md", "冷启动顺序", "有效", "与 lib/boot 一致", "保持"],
            ["docs/visual-acceptance.md", "五屏验收策略", "有效", "双向断言自洽", "保持"],
            ["docs/local-library-export.md", "本机库导出 + 导入", "有效", "与代码一致", "修索引（F-018）"],
            ["docs/code-audit.md / roadmap.md / nowave-api-gap-audit.md", "历史与快照", "有效（历史）", "内容为时点记录", "标注为 snapshot 类"],
            ["docs/multi-source-program.md / notion-content-source-assessment.md / privacy-policy-draft.md", "未实现方案", "draft（已标）", "状态头已是 draft", "保持"],
            ["docs/adr/0001–0012", "12 条架构决策", "有效", "状态头齐全", "保持"],
            ["docs/archive/*（2 份）", "历史快照", "有意归档", "状态头 archived，CI 校验", "保持"],
            ["其余 33 份专题文档", "各功能边界", "有效", "逐份核对路径引用，仅历史性引用失效", "保持"],
        ],
        "plan": [
            "修 F-017 / F-018 / F-019 三处漂移（它们都在「新人的第一站」上）。",
            "把 check_doc_claims.sh 的路径正则从 lib|docs 扩展到 .github|tool|scripts|test|assets|android|ios|macos|windows，并给「已删除 / 待创建 / 外部产物」加显式豁免语法。",
            "给文档加机器可读的类别：contract / snapshot / draft；引用检查扩到全部 contract 类。",
            "把 workflow 作业名、门禁阈值、产物文件名、Flutter/JDK 版本纳入「事实一致性」检查。",
        ],
        "prevent": [
            "状态头统一为「状态 | 类别 | 最后核对：日期 @ commit」，并加一条 CI 检查：commit 必须存在。",
            "PR 约束：改了 lib/features/<f>/domain/ 下的契约，必须在同一 PR 更新 docs/features.md 与状态头。",
            "索引条目加「类别 + 核对日期」两列，让 Agent 能跳过 snapshot 类以省 token（62 份 ≈ 2.5 万 token）。",
            "给「事实锚点型文档」（roadmap / code-audit）区分「已落地」与「待办」两种锚点写法。",
        ],
    },
]

CAT_LABEL = {
    "一致性": "重点一：代码杂乱、样式与组件不统一",
    "硬编码": "重点二：硬编码问题",
    "重复逻辑": "重点三：重复逻辑实现",
    "冗余残留": "重点四：冗余代码与残留",
    "文档": "重点五：文档堆积、过期与混乱",
    "流程": "重点五 / 工程流程",
    "未来优化": "未来优化方向与最佳实践建议",
}

JUDGE_CLASS = {
    "一致": "ok",
    "ok": "ok",
    "局部": "warn",
    "需收敛": "warn",
    "不一致": "bad",
    "需修": "bad",
}

FOCUS_META = {
    "focus1": (["维度", "规范", "实际", "判断", "关联"], "judge"),
    "focus2": (["类型", "次数", "分布", "判断"], "judge"),
    "focus3": (["位置 A", "位置 B", "相同窗口", "行为差异", "建议"], "plain"),
    "focus4": (["残留项", "现状", "建议", "编号", "证据"], "plain"),
    "focus5": (["文档", "用途", "状态", "发现", "建议"], "plain"),
}

DIMENSIONS = [
    {
        "t": "功能实现",
        "v": "核心流程完整，与文档相符；缺 4 项依赖外部的能力",
        "pts": [
            "读 / 写 / 发 / 评 / 离线 / 编辑台 / Notion bundle / 双语，均有实现与测试",
            "README 功能表 14 行逐条核对，除「本机文章库」缺失外均相符",
            "未实现：举报屏蔽（等后端 #18）、通用链接（等域名 #367）、生产签名（等 owner #368）",
            "没有任何半成品页面或点了没反应的入口",
        ],
    },
    {
        "t": "正确性与健壮性",
        "v": "很强：账号围栏、幂等、条件写、超时、单飞都有一处定义与测试",
        "pts": [
            "NowaveSessionFence(userId, generation) 防止响应跨账号落地",
            "发布队列用 Idempotency-Key；编辑器用条件写，冲突走版本冲突复核",
            "超时一处定义：普通 30s、媒体 90s（按 1Mbit/s 弱上行算出）、Notion 导入 2min",
            "唯一短板：私信角标显示近似值，界面未表达（F-012）",
        ],
    },
    {
        "t": "可维护性",
        "v": "守卫测试体系出色；目录命名、循环依赖、公共模块索引是短板",
        "pts": [
            "约 30 个扫描式守卫测试，每道门都有「扫描能看到自己」的反向断言",
            "最大文件 957 行，无「上帝文件」；strict-casts: true；Either<Failure,T> 贯穿",
            "25 个直接依赖，sqlite3/drift 精确钉住并写明理由",
            "3 组循环依赖无门禁（F-013/14/15）；3 组同义词两种拼法（F-003）",
        ],
    },
    {
        "t": "可观测性",
        "v": "无遥测（有意为之），但有脱敏诊断与用户主动导出",
        "pts": [
            "AppLogger：release 只进进程内有界缓冲，不记 token/邮箱/正文/查询串",
            "诊断页可查看 / 复制 / 导出（脱敏）→ 交给系统分享面板，应用不自动上传",
            "健康探针有超时与「不确定」态；连接检查有合并与去重",
            "代价：无法知道多少人遇到某问题 → #364/#365 这类真实验收更必要",
        ],
    },
    {
        "t": "安全与隐私",
        "v": "未发现高危问题",
        "pts": [
            "全仓只有 1 处 launchUrl( 调用（article_resource_opener.dart:84），外加关于页的编译期常量 mailto:",
            "URL 白名单：仅 http(s)、禁内嵌凭据、站点相对值只对可信 WEB_BASE_URL 解析、不从 API origin 猜",
            "会话令牌存平台安全存储；SQLite → 安全存储的迁移先写后读再删",
            "allowBackup=false + 显式 backup/data_extraction 排除；env.json 被 gitignore 且有 CI 断言",
            "未做依赖漏洞扫描（本次未联网拉取漏洞库）",
        ],
    },
    {
        "t": "性能与成本",
        "v": "无明显瓶颈；本项目不调用任何 LLM 或外部 AI API",
        "pts": [
            "8 处 memCacheWidth/cacheWidth 约束解码尺寸；封面裁剪在后台 isolate",
            "全部分页（cursor 或 offset + 去重）；缓存上限 500 行；通知/私信不轮询",
            "离线书库是有界 substring 检索而非 FTS，文档已如实说明",
            "对 Agent 的 token 成本：62 份文档全量入上下文 ≈ 2.5 万 token，建议按类别过滤",
        ],
    },
    {
        "t": "工程流程",
        "v": "CI 与合同极强，门禁覆盖面有 4 个盲区",
        "pts": [
            "6 关 CI：agent-contract / environment-contract / format / analyze / test / android-release",
            "行覆盖率 ≥ 85% 硬门禁（tool/ci/coverage_threshold.json，只升不降）",
            "AGENTS.md 工程合同 + docs/agent-development.md 流程 + PR 模板 + 2 个 issue 模板",
            "盲区：文档路径检查范围窄（F-020）、无循环依赖检查（F-022）、令牌守卫扫描面窄（F-010）、无「仅测试使用的符号」检查（F-016）",
        ],
    },
    {
        "t": "Agent 友好度",
        "v": "优秀，全仓库少见；主要风险是「先例压过规则」",
        "pts": [
            "加分：AGENTS.md 是可执行合同并解释「为什么」；agent-development.md 点名两个真实踩过的坑；12 条 ADR",
            "加分：约 30 道守卫把规范变成机器可验证的事实；docs/agent-testers.md 提供 6 人设 × 17 界面巡检",
            "扣分：26 个散落的分页常量、20 处 withAlpha 字面量、75 处原生按钮——Agent 看到先例会跟着先例写",
            "扣分：没有公共模块索引，Agent 容易重造 NoWavePressable / showSnackBar",
            "扣分：文档索引会骗人（docs/README.md 说「为什么没有导入」）",
        ],
    },
]

ROADMAP = [
    {
        "phase": "立即处理",
        "span": "S · 1–2 天",
        "items": [
            ("F-010", "补齐令牌守卫的扫描面（先立冻结预算，再逐条扩规则）", []),
            ("F-017", "修 troubleshooting.md 的失效引用（新人第一站）", []),
            ("F-018", "修 docs/README.md 的索引行", []),
            ("F-019", "README 功能表 + features.md 补「本机文章库」", []),
            ("F-015", "删两条未使用的 app_router import（零风险，顺手消除一条环）", []),
        ],
    },
    {
        "phase": "短期",
        "span": "M · 1–2 周",
        "items": [
            ("F-020", "check_doc_claims.sh 路径规则扩展 + workflow 作业名检查", ["F-017"]),
            ("F-005/006/007/009", "收敛透明度 / 图标尺寸 / 点击区 / 分隔线字面量", ["F-010"]),
            ("F-008", "26 个上限常量搬家 + 冻结预算", []),
            ("F-022", "循环依赖 / 未使用 import 守卫", ["F-013", "F-014", "F-015"]),
            ("B-005", "建可检索的公共模块索引", []),
        ],
    },
    {
        "phase": "中期",
        "span": "M–L · 1 个月",
        "items": [
            ("F-011", "标签页与分类页合并（页面 + bloc）", ["F-008"]),
            ("F-012", "角标 cubit 合并 + 解决近似语义", ["产品决定"]),
            ("F-013/014", "Notion 导入环拆分", []),
            ("F-002", "共享控件目录归一 + 清单补全", []),
            ("F-003", "目录命名一次性归一", []),
            ("F-001", "75 处原生组件分 3 批迁移", ["B-003"]),
            ("F-004/016", "标签外壳抽取 + 死代码清理", []),
            ("B-001/006", "事实一致性检查 + 锚点提示", []),
        ],
    },
    {
        "phase": "长期",
        "span": "L · 一个季度",
        "items": [
            ("B-004", "结构级 / 像素级 golden 视觉回归", []),
            ("B-002", "文档漂移检测", ["F-021"]),
            ("F-021", "文档三分类 + 引用检查扩面", ["F-020"]),
            ("#364/365/367/368", "四条真机 / 真部署验收（需 owner 提供 staging 后端、域名、设备与签名材料）", ["owner"]),
        ],
    },
]

APPENDIX = [
    ("覆盖范围", [
        "lib/core/ 全部 13 个子目录、114 个 Dart 文件：逐文件阅读与静态扫描",
        "lib/features/ 6 个 feature 365 个文件：目录、入口、bloc、仓库层；重点阅读 blog / local_library / auth / messages / notifications",
        "lib/di/、lib/boot/、lib/router/、lib/l10n/：全部阅读",
        "test/ 319 个 *_test.dart：目录与守卫测试逐个阅读；未逐行阅读全部断言",
        "docs/ 62 份：全部读取状态头与结构；30+ 份做代码比对",
        ".github/ 6 个 workflow + 2 个 issue 模板 + dependabot + PR 模板：全部阅读",
        "tool/ 59 个脚本 + scripts/ 15 个脚本：全部列出；可执行者实跑",
        "android/ ios/ macos/ windows/：目录与关键配置核对，未构建",
        "Git 历史：git fetch --unshallow 恢复 1101 个提交，用以判断文档与代码谁更新",
        "GitHub issues：6 条 open + 100 条 closed",
    ]),
    ("未覆盖范围", [
        "未运行 Flutter / Dart：沙箱无 SDK，flutter test（319 个测试文件）、flutter analyze、dart format 全部未执行",
        "未构建任何平台产物（Android APK / iOS IPA / 桌面）",
        "未连任何后端（no-wave API 未部署、无 staging）",
        "未做真机 / 模拟器验证（读屏、字号、键盘、视觉）",
        "未做像素级视觉审查（仓库无 golden）",
        "未审计 no-wave 后端仓库（只按客户端视角记录差距）",
        "未做依赖漏洞扫描（未联网拉取漏洞库）",
    ]),
    ("检查方法与命令", [
        "硬编码扫描（自写 Python 文本扫描）：十六进制颜色 / Color(0x…) / withAlpha(…) / Icon(size:) / Container(w,h) / Size(w,h) / Divider(height|thickness) / Duration(...) / 顶层 const int / URL 字面量",
        "重复实现检测：标识符归一化后 14-gram 滑窗 + md5 分桶，跨文件计数（给候选，人工判断）",
        "循环依赖：文件级 import 图 + Tarjan 强连通分量",
        "死代码：文件级 import 图入度 + 公开符号跨仓引用计数（排除 part of 文件）",
        "文档核对：对全部活文档套用 docs_contract_test 的「引用必须存在」逻辑；扩展 check_doc_claims.sh 的路径正则后重扫",
        "bash tool/ci/check_doc_claims.sh → 通过",
        "python3 tool/ci/check_ci_tooling.py → 通过",
        "python3 tool/ci/check_core_dependencies.py → 通过",
        "bash tool/ci/validate_agent_contract.sh → 通过",
        "python3 -m unittest discover -s scripts/tests -p 'test_*.py' → 34 项全过",
        "python3 -m unittest discover -s tool/ci -p 'test_check*.py' → 86 项全过",
        "python3 -m unittest discover -s tool/release -p 'test_*.py' → 16 项全过",
    ]),
    ("全部假设", [
        "评审对象是 main（274cdf74）在 arena/cecaa323-flutter-blog 分支上的状态，与 main 内容一致。",
        "GitHub issues 状态取自 2026-12-06 的 gh issue list，此后会变化。",
        "「CI 全绿」按仓库的 CI 记录与工作流定义推断——本次未运行 CI。",
        "本次实跑的 Python 门禁（136 项）与 3 个 shell 脚本的结果是真实观察到的；Dart 侧的一切结论都是静态的。",
        "「本机文章库导入是整库替换、只认 backup」是有意为之（docs/local-library-export.md 有论证），不是缺陷。",
        "「私信角标是近似值」是有意为之（cubit 文档注释写明），缺陷在于界面没表达这一点。",
        "75 处原生 Material 组件是已知冻结预算（#373 的设计），缺陷在于没有排期，而不是守卫失效。",
    ]),
]


def render_issue_card(it, prefix):
    labels_html = "".join(
        f'<span class="lab">{e(l)}</span>' for l in it["labels"]
    )
    existing = ""
    if it.get("existing"):
        existing = (
            f'<span class="chip chip-link" title="与已有 issue 关联">关联 {e(it.get("existing"))}</span>'
        )
    if it["tooLong"]:
        link_block = (
            f'<p class="warn">完整预填链接长度 {it["linkLen"]} 字符，超过 6000 字符的稳妥上限，'
            f'可能被 GitHub 截断。<b>建议：点「精简链接」打开新建页，再把「复制正文」的内容'
            f'粘贴进正文框。</b></p>'
            f'<div class="actions">'
            f'<a class="btn btn-primary" href="{e(it["slim"])}" target="_blank" rel="noopener">'
            f'精简链接（仅标题 + 标签，配合复制正文）</a>'
            f'<a class="btn" href="{e(it["link"])}" target="_blank" rel="noopener">'
            f'完整预填链接（较长，可能被截断）</a>'
            f'</div>'
        )
    else:
        link_block = (
            f'<a class="btn btn-primary" href="{e(it["link"])}" target="_blank" rel="noopener">'
            f'一键预填充并打开 GitHub</a>'
        )
    return f"""
<details class="card" data-id="{e(it['id'])}" data-sev="{e(it['sev'])}" data-cat="{e(it['cat'])}" data-kind="{e(it['kind'])}" data-title="{e(it['title'].lower())}">
  <summary>
    <span class="sev sev-{e(it['sev'])}">{e(it['sev'])}</span>
    <span class="iid">{e(it['id'])}</span>
    <span class="ttl">{e(it['title'])}</span>
    <span class="meta">{e(CAT_LABEL.get(it['cat'], it['cat']))} · {e(it['kind'])} · 置信度 {e(it['conf'])}</span>
  </summary>
  <div class="body">
    <div class="tags">{labels_html}{existing}</div>
    <div class="actions">
      {link_block}
      <button class="btn" data-copy="title" data-id="{e(it['id'])}">复制标题</button>
      <button class="btn" data-copy="body" data-id="{e(it['id'])}">复制正文</button>
      <span class="hint">labels 可能尚未在仓库中创建，正文里已写明建议标签。</span>
    </div>
    <pre class="issue-body">{e(it['body'])}</pre>
  </div>
</details>
"""


def build_html():
    issue_html = "\n".join(render_issue_card(i, "F") for i in ALL_ISSUES)

    existing_html = ""
    for ex in EXISTING:
        badge = {
            "部分完成": "badge-part",
            "仍有效": "badge-open",
            "建议关闭": "badge-closed",
        }.get(ex["state"], "")
        existing_html += f"""
<details class="card card-existing">
  <summary>
    <span class="iid">#{ex['num']}</span>
    <span class="ttl">{e(ex['title'])}</span>
    <span class="badge {badge}">{e(ex['state'])}</span>
  </summary>
  <div class="body">
    <p><a href="{e(ex['url'])}" target="_blank" rel="noopener">{e(ex['url'])}</a></p>
    <h4>对照代码的判断依据</h4>
    <pre class="issue-body">{e(ex['evidence'])}</pre>
    <h4>建议的评论文本（GitHub 无法用链接预填评论或直接关闭 issue，请复制后手动粘贴）</h4>
    <pre class="issue-body" id="ex-{ex['num']}">{e(ex['comment'])}</pre>
    <div class="actions">
      <button class="btn" data-copy="existing" data-target="ex-{ex['num']}">复制评论文本</button>
      <a class="btn btn-primary" href="{e(ex['url'])}" target="_blank" rel="noopener">打开该 issue</a>
    </div>
  </div>
</details>
"""

    score_html = ""
    for name, score, why in SCORES:
        pct = int(score * 10)
        color = "#c0392b" if score < 6 else ("#d68910" if score < 8 else "#1e8449")
        score_html += f"""
    <div class="score">
      <div class="score-top"><span class="score-name">{e(name)}</span><span class="score-num" style="color:{color}">{score}<small>/10</small></span></div>
      <div class="bar"><i style="width:{pct}%;background:{color}"></i></div>
      <div class="score-why">{e(why)}</div>
    </div>"""

    focus_html = ""
    for f in FOCUS:
        headers, kind = FOCUS_META[f["id"]]
        cells = []
        for r in f["rows"]:
            if kind == "judge":
                cls = JUDGE_CLASS.get(r[3], "bad")
                tail = e(r[4]) if len(r) > 4 else ""
                cells.append(
                    "<tr><td>%s</td><td>%s</td><td>%s</td>"
                    "<td><span class='tag-%s'>%s</span></td><td>%s</td></tr>"
                    % (e(r[0]), e(r[1]), e(r[2]), cls, e(r[3]), tail)
                )
            else:
                cells.append(
                    "<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>"
                    % (e(r[0]), e(r[1]), e(r[2]), e(r[3]), e(r[4]) if len(r) > 4 else "")
                )
        rows = "".join(cells)
        head = "".join("<th>%s</th>" % e(h) for h in headers)
        plan = "".join(f"<li>{e(p)}</li>" for p in f["plan"])
        prevent = "".join(f"<li>{e(p)}</li>" for p in f["prevent"])
        focus_html += f"""
<section class="block" id="{f['id']}">
  <h3>{e(f['title'])} <span class="sev sev-{e(f['sev'])}">{e(f['sev'])}</span></h3>
  <p class="verdict"><b>现状结论：</b>{e(f['verdict'])}</p>
  <div class="tw"><table>
    <thead><tr>{head}</tr></thead>
    <tbody>{rows}</tbody>
  </table></div>
  <div class="cols2">
    <div class="panel"><h4>整改路线</h4><ul>{plan}</ul></div>
    <div class="panel"><h4>预防机制</h4><ul>{prevent}</ul></div>
  </div>
</section>"""

    dim_html = ""
    for d in DIMENSIONS:
        pts = "".join(f"<li>{e(p)}</li>" for p in d["pts"])
        dim_html += f"""
<div class="panel dim"><h4>{e(d['t'])}</h4><p class="dimv">{e(d['v'])}</p><ul>{pts}</ul></div>"""

    road_html = ""
    for r in ROADMAP:
        items = "".join(
            f"<li><b>{e(i[0])}</b> {e(i[1])}"
            + (
                f"<span class='dep'>依赖：{e('、'.join(i[2]))}</span>"
                if i[2]
                else ""
            )
            + "</li>"
            for i in r["items"]
        )
        road_html += f"""
<div class="road"><h4>{e(r['phase'])} <small>{e(r['span'])}</small></h4><ul>{items}</ul></div>"""

    appendix_html = ""
    for title, items in APPENDIX:
        lis = "".join(f"<li>{e(x)}</li>" for x in items)
        appendix_html += f"<div class='panel'><h4>{e(title)}</h4><ul>{lis}</ul></div>"

    top5_html = "".join(
        f"<li><b>{e(i[0])}</b> — {e(i[1])}<br><span class='why'>{e(i[2])}</span></li>"
        for i in TOP5
    )

    issues_json = json.dumps(
        {i["id"]: {"title": i["title"], "body": i["body"]} for i in ALL_ISSUES},
        ensure_ascii=False,
    )
    existing_json = json.dumps(
        {str(ex["num"]): ex["comment"] for ex in EXISTING}, ensure_ascii=False
    )

    slots = {
        "score_html": score_html,
        "top5_html": top5_html,
        "focus_html": focus_html,
        "dim_html": dim_html,
        "road_html": road_html,
        "appendix_html": appendix_html,
        "issue_html": issue_html,
        "existing_html": existing_html,
        "issues_json": issues_json,
        "existing_json": existing_json,
        "review_md_json": json.dumps(REVIEW_MD, ensure_ascii=False),
        "sev_counts": json.dumps(
            {
                s: sum(1 for i in ALL_ISSUES if i["sev"] == s)
                for s in ["P0", "P1", "P2", "P3"]
            },
            ensure_ascii=False,
        ),
        "cats_json": json.dumps(CATS, ensure_ascii=False),
        "kinds_json": json.dumps(KINDS, ensure_ascii=False),
        "total_issues": str(len(ALL_ISSUES)),
        "total_focus": str(len(FOCUS)),
    }
    out = TEMPLATE
    for key, val in slots.items():
        out = out.replace("{" + key + "}", val)
    return out


TEMPLATE = r"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>No Wave（flutter-blog）全面代码评审报告 · 2026-12-06</title>
<style>
:root{
  --bg:#f6f4ef; --panel:#fffdf8; --ink:#1a1714; --muted:#6b635a; --line:#e2ddd2;
  --accent:#c2410c; --accent-soft:#fdece3; --ok:#1e7a45; --warn:#a16207; --bad:#b3261e;
  --p0:#7f1d1d; --p1:#b3261e; --p2:#a16207; --p3:#3f6212;
  --code:#f2efe8; --shadow:0 1px 3px rgba(0,0,0,.06),0 8px 24px rgba(0,0,0,.05);
}
html[data-theme="dark"]{
  --bg:#141210; --panel:#1d1a17; --ink:#ece7de; --muted:#a49b8f; --line:#302b26;
  --accent:#fb923c; --accent-soft:#2b1c12; --ok:#4ade80; --warn:#fbbf24; --bad:#f87171;
  --p0:#ef4444; --p1:#f87171; --p2:#fbbf24; --p3:#a3e635;
  --code:#211e1a; --shadow:0 1px 3px rgba(0,0,0,.4),0 8px 24px rgba(0,0,0,.35);
}
@media (prefers-color-scheme: dark){
  html:not([data-theme="light"]){
    --bg:#141210; --panel:#1d1a17; --ink:#ece7de; --muted:#a49b8f; --line:#302b26;
    --accent:#fb923c; --accent-soft:#2b1c12; --ok:#4ade80; --warn:#fbbf24; --bad:#f87171;
    --p0:#ef4444; --p1:#f87171; --p2:#fbbf24; --p3:#a3e635;
    --code:#211e1a; --shadow:0 1px 3px rgba(0,0,0,.4),0 8px 24px rgba(0,0,0,.35);
  }
}
*{box-sizing:border-box}
html{scroll-behavior:smooth;scroll-padding-top:72px}
body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.7 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Hiragino Sans GB","Microsoft YaHei",sans-serif;-webkit-text-size-adjust:100%}
.wrap{max-width:1080px;margin:0 auto;padding:0 16px 80px}
header.top{position:sticky;top:0;z-index:50;background:color-mix(in srgb,var(--bg) 88%,transparent);backdrop-filter:blur(10px);border-bottom:1px solid var(--line)}
.topin{max-width:1080px;margin:0 auto;padding:10px 16px;display:flex;gap:12px;align-items:center;flex-wrap:wrap}
.brand{font-weight:800;letter-spacing:.02em;margin-right:auto;display:flex;align-items:center;gap:8px}
.brand small{font-weight:500;color:var(--muted);font-size:12px}
nav.topnav{display:flex;gap:4px;flex-wrap:wrap}
nav.topnav a{color:var(--muted);text-decoration:none;font-size:13px;padding:4px 8px;border-radius:7px}
nav.topnav a:hover{background:var(--panel);color:var(--ink)}
.btn{font:inherit;font-size:13px;padding:6px 12px;border-radius:8px;border:1px solid var(--line);background:var(--panel);color:var(--ink);cursor:pointer;text-decoration:none;display:inline-block}
.btn:hover{border-color:var(--accent);color:var(--accent)}
.btn-primary{background:var(--accent);border-color:var(--accent);color:#fff}
.btn-primary:hover{opacity:.9;color:#fff}
h1{font-size:26px;line-height:1.3;margin:26px 0 6px}
h2{font-size:20px;margin:38px 0 12px;padding-bottom:8px;border-bottom:2px solid var(--line)}
h3{font-size:17px;margin:26px 0 10px}
h4{font-size:14px;margin:14px 0 6px;color:var(--muted);text-transform:none;letter-spacing:.02em}
p{margin:10px 0}
a{color:var(--accent)}
.sub{color:var(--muted);font-size:14px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:12px;margin:10px 0;overflow:hidden;box-shadow:var(--shadow)}
.card>summary{cursor:pointer;padding:12px 14px;list-style:none;display:flex;gap:10px;align-items:flex-start;flex-wrap:wrap}
.card>summary::-webkit-details-marker{display:none}
.card>summary:hover{background:var(--code)}
.card .ttl{font-weight:600;flex:1 1 320px;min-width:0}
.card .meta{color:var(--muted);font-size:12px;flex:1 1 100%}
.card .body{padding:0 14px 14px;border-top:1px solid var(--line)}
.sev{font-size:11px;font-weight:800;padding:2px 7px;border-radius:6px;color:#fff;flex:0 0 auto;margin-top:2px}
.sev-P0{background:var(--p0)}.sev-P1{background:var(--p1)}.sev-P2{background:var(--p2)}.sev-P3{background:var(--p3)}
.sev-P2,.sev-P3{color:#221c14}
html[data-theme="dark"] .sev-P2,html[data-theme="dark"] .sev-P3{color:#141210}
.iid{font:700 12px/1.7 ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--accent);flex:0 0 auto;margin-top:2px}
.tags{display:flex;gap:6px;flex-wrap:wrap;margin:12px 0}
.lab{font-size:11px;padding:2px 8px;border-radius:99px;background:var(--accent-soft);color:var(--accent);border:1px solid color-mix(in srgb,var(--accent) 30%,transparent)}
.chip{font-size:11px;padding:2px 8px;border-radius:99px;border:1px solid var(--line);color:var(--muted)}
.badge{font-size:11px;font-weight:700;padding:2px 9px;border-radius:99px}
.badge-part{background:#fde68a;color:#78350f}.badge-open{background:#bfdbfe;color:#1e3a8a}.badge-closed{background:#bbf7d0;color:#14532d}
html[data-theme="dark"] .badge-part{background:#78350f;color:#fde68a}
html[data-theme="dark"] .badge-open{background:#1e3a8a;color:#bfdbfe}
html[data-theme="dark"] .badge-closed{background:#14532d;color:#bbf7d0}
.actions{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin:12px 0}
.hint,.why{color:var(--muted);font-size:12px}
.warn{background:#fef3c7;color:#78350f;padding:8px 10px;border-radius:8px;font-size:13px}
html[data-theme="dark"] .warn{background:#78350f;color:#fde68a}
pre.issue-body{background:var(--code);border:1px solid var(--line);border-radius:10px;padding:12px 14px;overflow:auto;max-height:520px;font:12.5px/1.65 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap;word-break:break-word}
.tw{overflow-x:auto;-webkit-overflow-scrolling:touch;border:1px solid var(--line);border-radius:10px}
table{border-collapse:collapse;width:100%;min-width:560px;font-size:13.5px}
th,td{text-align:left;padding:8px 10px;border-bottom:1px solid var(--line);vertical-align:top}
th{background:var(--code);font-weight:700;white-space:nowrap}
tr:last-child td{border-bottom:none}
.tag-ok{color:var(--ok);font-weight:700}.tag-warn{color:var(--warn);font-weight:700}.tag-bad{color:var(--bad);font-weight:700}
.panel{background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:14px 16px;margin:10px 0;box-shadow:var(--shadow)}
.cols2{display:grid;grid-template-columns:1fr 1fr;gap:12px}
@media(max-width:760px){.cols2{grid-template-columns:1fr}}
.panel ul{margin:6px 0 0;padding-left:20px}
.panel li{margin:4px 0}
.verdict{background:var(--panel);border-left:4px solid var(--accent);border-radius:0 10px 10px 0;padding:10px 14px;margin:12px 0}
.grid2{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:12px}
.score{background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:12px 14px}
.score-top{display:flex;justify-content:space-between;align-items:baseline;gap:8px}
.score-name{font-weight:700}
.score-num{font-size:22px;font-weight:800}
.score-num small{font-size:12px;color:var(--muted);font-weight:500}
.bar{height:7px;background:var(--code);border-radius:99px;overflow:hidden;margin:6px 0}
.bar i{display:block;height:100%;border-radius:99px}
.score-why{color:var(--muted);font-size:12.5px}
.stat{display:flex;gap:8px;flex-wrap:wrap;margin:12px 0}
.stat div{background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:8px 14px;font-size:13px}
.stat b{font-size:18px}
.tabs{display:flex;gap:6px;flex-wrap:wrap;margin:12px 0 0;position:sticky;top:56px;z-index:20;background:var(--bg);padding:8px 0}
.tabs button{font:inherit;font-size:13px;padding:6px 12px;border-radius:99px;border:1px solid var(--line);background:var(--panel);color:var(--muted);cursor:pointer}
.tabs button[aria-selected="true"]{background:var(--accent);border-color:var(--accent);color:#fff}
.tabpane{display:none;padding-top:12px}
.tabpane.active{display:block}
.filters{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin:10px 0;background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:10px 12px}
.filters select,.filters input{font:inherit;font-size:13px;padding:5px 9px;border-radius:8px;border:1px solid var(--line);background:var(--bg);color:var(--ink)}
.filters input{flex:1 1 200px;min-width:150px}
.count{color:var(--muted);font-size:12.5px}
pre.md{background:var(--code);border:1px solid var(--line);border-radius:10px;padding:14px;overflow:auto;max-height:640px;font:12.5px/1.7 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap;word-break:break-word}
.mdrender{background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:6px 18px 18px;max-height:640px;overflow:auto}
.mdrender h1{font-size:21px;margin:20px 0 6px}
.mdrender h2{font-size:17px;margin:22px 0 6px;padding-bottom:6px;border-bottom:1px solid var(--line)}
.mdrender h3{font-size:15px;margin:18px 0 4px}
.mdrender h4{font-size:13.5px;margin:14px 0 4px}
.mdrender p{margin:8px 0;font-size:14px}
.mdrender ul,.mdrender ol{margin:8px 0;padding-left:22px}
.mdrender li{margin:3px 0;font-size:14px}
.mdrender code{background:var(--code);border:1px solid var(--line);border-radius:5px;padding:1px 5px;font:12.5px ui-monospace,SFMono-Regular,Menlo,monospace}
.mdrender pre.mdcode{background:var(--code);border:1px solid var(--line);border-radius:10px;padding:12px 14px;overflow:auto;font:12.5px/1.65 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap}
.mdrender blockquote{margin:10px 0;padding:2px 14px;border-left:3px solid var(--accent);background:var(--code);border-radius:0 8px 8px 0;color:var(--muted)}
.mdrender hr{border:0;border-top:1px solid var(--line);margin:18px 0}
.mdrender table{min-width:520px;font-size:13px}
.mdrender th,.mdrender td{padding:6px 9px}
@media(max-width:760px){.mdrender{padding:4px 12px 14px}.mdrender p,.mdrender li{font-size:13.5px}}
details.mdwrap>summary{cursor:pointer;padding:12px 14px;background:var(--panel);border:1px solid var(--line);border-radius:12px;font-weight:700}
details.mdwrap[open]>summary{border-radius:12px 12px 0 0}
details.mdwrap>div{border:1px solid var(--line);border-top:none;border-radius:0 0 12px 12px;padding:12px}
.road{background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:12px 16px;margin:10px 0}
.road h4{margin:0 0 6px;color:var(--ink);font-size:15px}
.road h4 small{color:var(--muted);font-weight:400;margin-left:8px}
.dep{display:block;color:var(--warn);font-size:12px}
.dimv{color:var(--accent);font-weight:600}
.legend{display:flex;gap:10px;flex-wrap:wrap;font-size:12px;color:var(--muted);margin:8px 0}
.chip-ok{color:var(--ok);font-weight:700}.chip-warn{color:var(--warn);font-weight:700}.chip-bad{color:var(--bad);font-weight:700}
.footer{margin-top:50px;padding-top:16px;border-top:1px solid var(--line);color:var(--muted);font-size:12.5px}
.fig{background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:10px;overflow-x:auto}
.fig svg{display:block;min-width:640px;width:100%;height:auto}
.note{background:var(--accent-soft);border:1px solid color-mix(in srgb,var(--accent) 30%,transparent);border-radius:10px;padding:10px 14px;font-size:13.5px;margin:12px 0}
.toast{position:fixed;left:50%;transform:translateX(-50%);bottom:26px;background:var(--ink);color:var(--bg);padding:9px 18px;border-radius:99px;font-size:13.5px;opacity:0;pointer-events:none;transition:opacity .2s;z-index:99}
.toast.on{opacity:.96}
@media print{nav.topnav,.tabs,.filters,.actions{display:none}.card{break-inside:avoid}body{background:#fff}}
</style>
</head>
<body>
<header class="top">
  <div class="topin">
    <div class="brand">No Wave 评审报告 <small>flutter-blog · 2026-12-06</small></div>
    <nav class="topnav">
      <a href="#overview">总览</a>
      <a href="#guide">项目讲解</a>
      <a href="#focus">重点五类</a>
      <a href="#dims">常规维度</a>
      <a href="#issues">问题清单</a>
      <a href="#existing">已有 issue</a>
      <a href="#road">路线图</a>
      <a href="#full">评审全文</a>
      <a href="#appendix">附录</a>
    </nav>
    <button class="btn" id="themeBtn" title="切换浅色 / 深色">◐</button>
  </div>
</header>

<div class="wrap">

<section id="overview">
  <h1>No Wave（flutter-blog）全面代码评审</h1>
  <p class="sub">评审日期 2026-12-06 ｜ 分支 <code>arena/cecaa323-flutter-blog</code>（基于 <code>main@274cdf74</code>）｜
  评审对象：项目整体（代码 + 文档 + 工程流程 + 已有 issue 状态）</p>

  <div class="note">
    <b>一句话结论：</b>No Wave 是一个<b>工程质量显著高于同规模开源项目</b>的 Flutter 客户端——
    62 份带状态头与核对日期的文档、12 条 ADR、约 30 道自动守卫测试、6 关 CI、85% 的覆盖率硬门禁、
    一份写给 AI Agent 的工程合同。本次评审<b>没有发现 P0 级问题，也没有发现安全缺陷</b>。
    发现的问题集中在「<b>守卫的扫描面比规则窄</b>」这一类系统性缺口上，
    并由此派生出可量化的存量不一致与三处实质的文档漂移。
  </div>

  <div class="stat" id="stats"></div>

  <h3>总体评分</h3>
  <div class="grid2">{score_html}</div>

  <h3>最需要优先处理的 Top 5</h3>
  <div class="panel"><ol>{top5_html}</ol></div>

  <h3>评审范围与限制</h3>
  <div class="panel">
    <ul>
      <li><b>已覆盖：</b><code>lib/</code> 全部 502 个 Dart 文件（约 72,500 行）、<code>test/</code> 319 个测试文件、
      <code>docs/</code> 62 份、<code>.github/</code> 全部工作流与模板、<code>tool/</code> 与 <code>scripts/</code> 全部脚本、
      四个平台目录的关键配置、Git 历史（1101 个提交）、GitHub issues（6 open + 100 closed）。</li>
      <li><b>未覆盖：</b>沙箱内<b>没有 Flutter / Dart SDK</b>，因此 <code>flutter test</code>（319 个测试文件）、
      <code>flutter analyze</code>、<code>dart format</code> <b>全部未执行</b>；
      未构建任何平台产物；未连接任何后端；未做真机 / 模拟器验证；未做像素级视觉审查（仓库无 golden）；
      未做依赖漏洞扫描。</li>
      <li><b>本次实跑通过的门禁（真实观察到的退出码）：</b>
      <code>check_doc_claims.sh</code>、<code>check_ci_tooling.py</code>、<code>check_core_dependencies.py</code>、
      <code>validate_agent_contract.sh</code>、<code>scripts/tests</code> 34 项、<code>tool/ci</code> 86 项、
      <code>tool/release</code> 16 项 —— <b>合计 136 个 Python 测试全过</b>。</li>
      <li><b>结论的证据等级：</b>凡涉及 Dart 行为的结论均为静态分析；凡涉及仓库脚本的结论多为实跑。
      完整清单见<a href="#appendix">附录</a>，逐条问题的证据见<a href="#issues">问题清单</a>。</li>
    </ul>
  </div>
</section>

<section id="guide">
  <h2>项目讲解专区</h2>
  <div class="tabs" role="tablist">
    <button role="tab" aria-selected="true" data-t="g1">全貌</button>
    <button role="tab" aria-selected="false" data-t="g2">技术栈</button>
    <button role="tab" aria-selected="false" data-t="g3">架构与实现思路</button>
    <button role="tab" aria-selected="false" data-t="g4">部署指南</button>
    <button role="tab" aria-selected="false" data-t="g5">用户手册</button>
    <button role="tab" aria-selected="false" data-t="g6">开发者上手</button>
    <button role="tab" aria-selected="false" data-t="g7">术语表</button>
  </div>

  <div class="tabpane active" id="g1">
    <div class="panel">
      <h4>这是什么</h4>
      <p><b>No Wave（无浪潮）</b>是一个用 Flutter 写的<b>移动端博客客户端</b>，连接你自己托管的博客后端
      no-wave（Node + TypeScript）。它让你在手机上读文章、写文章、评论、点赞、收藏、管理分类目录，
      并能把内容离线带在身上。</p>
      <p><b>Flutter</b> = Google 的跨平台 UI 框架，一份 Dart 代码同时编译成 Android、iOS、macOS、Windows 应用。
      <b>no-wave</b> = 本项目配套的博客服务端项目（另一个仓库），本仓库只是客户端。</p>
      <h4>给谁用</h4>
      <p>主要用户是自建博客的作者本人，以及他们的读者。读者拿到的是「一个能装在自己手机上的博客阅读器」；
      作者额外得到「在手机上写稿、排版、插图、发布」的能力，以及一个「不联网也能写」的本地稿库。</p>
      <h4>当前已实现的功能</h4>
      <div class="tw"><table>
        <thead><tr><th>领域</th><th>代码位置</th><th>状态</th></tr></thead><tbody>
        <tr><td>注册 / 登录 / 退出 / 改密 / 改邮箱 / 找回密码</td><td><code>lib/features/auth/</code>（39 文件）</td><td class="tag-ok">已实现</td></tr>
        <tr><td>Markdown 编辑器（工具栏、图片上传、专注模式）</td><td><code>features/blog/presentation/editor/</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>分页 Feed（最新 / 精选 / 收藏榜 / 关注）</td><td><code>blocs/blog*</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>标签浏览 / 分类目录浏览</td><td><code>tag_articles_*</code> / <code>category_articles_*</code></td><td class="tag-warn">已实现（两套平行实现，F-011）</td></tr>
        <tr><td>离线缓存阅读 + 本地全文检索（离线书库）</td><td><code>sqlite_blog_cache.dart</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td><b>本机文章库</b>（不登录也能写、整库导出 / 导入）</td><td><code>lib/features/local_library/</code>（16 文件）</td><td class="tag-bad">已实现，但 README 功能表里没有（F-019）</td></tr>
        <tr><td>点赞 / 收藏 / 嵌套评论 / 评论编辑</td><td><code>blog_liked_bloc</code>、<code>comment_bloc</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>作者主页 / 关注 / 粉丝 / 作者目录</td><td><code>lib/features/user/</code>（46 文件）</td><td class="tag-ok">已实现</td></tr>
        <tr><td>通知收件箱 / 私信</td><td><code>notifications/</code>、<code>messages/</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>阅读历史（带「读到 42%」）/ 长文目录 / 朗读 / 分享 / 深链</td><td><code>read_aloud/</code>、<code>article_share.dart</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>本地草稿（2 秒防抖）+ 离线发布队列（幂等键重试）</td><td><code>sqlite_draft_store</code>、<code>publish_queue_runner</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>精选书架策展（编辑者）/ 分类目录维护（编辑者）</td><td><code>featured_shelf_*</code>、<code>taxonomy_admin_*</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>Notion bundle 导入 / 导出</td><td><code>notion_import/</code>、<code>notion_export/</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>中文 / 英文界面</td><td><code>app_{zh,en}.arb</code>（各 1074 键，完全对齐）</td><td class="tag-ok">已实现</td></tr>
        <tr><td>数据导出（JSON，<b>不是完整备份</b>）</td><td><code>user_data_export.dart</code></td><td class="tag-ok">已实现</td></tr>
        <tr><td>举报 / 屏蔽</td><td>—</td><td class="tag-bad">未实现（依赖后端 #18）</td></tr>
        <tr><td>通用链接 / App Links / Universal Links</td><td>客户端解析已就绪</td><td class="tag-warn">未完成（依赖域名部署 #367）</td></tr>
        <tr><td>生产签名与发布</td><td><code>tool/release/</code> 齐备</td><td class="tag-warn">未执行（#368）</td></tr>
        <tr><td>真机无障碍（读屏 / 最大字号）验收</td><td>自动化已有，真机未做</td><td class="tag-warn">未完成（#365）</td></tr>
        </tbody></table></div>
      <h4>项目所处阶段：<b>可用（接近稳定），但尚未做真实部署验收</b></h4>
      <ul>
        <li><b>工程侧</b>指向「长期维护中」：1,101 个提交、6 关 CI、85% 覆盖率硬门禁、约 30 道守卫测试、12 条 ADR、7,368 行文档。</li>
        <li><b>功能侧</b>：核心用户流程（读、写、发、评、离线）都有实现与测试。</li>
        <li><b>但</b>：6 条 open issue 里有 4 条（#364、#365、#367、#368）是<b>真实部署 / 真机</b>验收，全部未做。
        #377 与 #381 的代码已全部落地，只差 owner 在真实部署上点一次。</li>
      </ul>
      <p><b>结论：</b>代码可以交付，功能可以演示，但「在真实后端与真机上完整可用」尚未被证据支持。
      这是当前最大的风险点，而它不是代码问题。</p>
    </div>
  </div>

  <div class="tabpane" id="g2">
    <div class="panel">
      <h4>技术栈一览</h4>
      <div class="tw"><table>
        <thead><tr><th>项</th><th>版本</th><th>负责什么</th><th>通俗解释</th><th>风险与替代</th></tr></thead><tbody>
        <tr><td>Flutter</td><td><b>3.47.8 严格锁定</b></td><td>整个 UI 与跨平台构建</td><td>一套代码写四个平台的界面</td><td>版本较新，锁定策略合理；release 严格校验，本地脚本只警告</td></tr>
        <tr><td>Dart</td><td>&gt;=3.10.0 &lt;4.0.0</td><td>语言</td><td>Flutter 的语言</td><td>与 Flutter 3.47.8 匹配，无风险</td></tr>
        <tr><td>flutter_bloc</td><td>^9.1.2</td><td>状态管理</td><td>一个「消息盒子」：界面发事件、bloc 处理并回状态</td><td>与仓库 Bloc/Cubit 风格一致，无第二套状态管理</td></tr>
        <tr><td>get_it</td><td>^9.3.0</td><td>依赖注入</td><td>一个「总机」：谁需要什么服务就向它要</td><td><code>lib/di/</code> 按 feature 分模块，测试解析每一个注册类型</td></tr>
        <tr><td>go_router</td><td>^18.1.4</td><td>路由与深链</td><td>一张「地图」：URL ↔ 页面</td><td>支持 <code>nowave://</code>；App Links 需原生配置（#367）</td></tr>
        <tr><td>drift</td><td><b>2.35.4 精确钉住</b></td><td>本地 SQLite</td><td>本机上的一个小数据库文件</td><td>Isar 已在 #107 移除（上游停止维护），是一次正确的止损</td></tr>
        <tr><td>http</td><td>^1.6.0</td><td>REST 客户端</td><td>发 HTTP 请求的底层库</td><td>客户端很薄；信封拆解、超时、401 重放、禁重定向都在上层</td></tr>
        <tr><td>fpdart</td><td>^1.1.1</td><td>错误模型</td><td>「要么成功，要么失败，且失败有类型」</td><td>全仓统一 <code>Either&lt;Failure,T&gt;</code></td></tr>
        <tr><td>flutter_localizations</td><td>SDK + ARB</td><td>中英界面</td><td>一个翻译表文件</td><td>两个 <code>.arb</code> 各 1074 键完全对齐；禁止硬编码文案</td></tr>
        <tr><td>cached_network_image</td><td>^4.0.7</td><td>封面 / 头像加载缓存</td><td>会记住看过图片的软件</td><td>配合 <code>memCacheWidth</code> 控制解码内存，8 处调用都做了尺寸约束</td></tr>
        <tr><td>image</td><td>^4.13.1</td><td>封面裁剪（纯 Dart isolate）</td><td>不依赖原生库的裁图工具</td><td>选纯 Dart 是为了不加原生插件，合理</td></tr>
        <tr><td>flutter_secure_storage</td><td>^11.2.0</td><td>会话令牌</td><td>把密码放进手机钥匙串</td><td>#46 落地；有 SQLite → 安全存储的迁移垫片</td></tr>
        <tr><td>url_launcher / share_plus</td><td>^6.3.1 / ^13.3.1</td><td>外链 / 系统分享</td><td>把内容交给系统分享面板</td><td><b>全仓只有 1 处 <code>launchUrl(</code> 调用</b>，有守卫测试</td></tr>
        <tr><td>file_selector</td><td>^1.1.0</td><td>选文件</td><td>系统文件选择器</td><td>无需存储权限</td></tr>
        </tbody></table></div>
      <h4>技术栈的一致性</h4>
      <p><b>未发现不一致：</b>没有两套状态管理、没有两套路由、没有两套 HTTP 客户端。
      依赖声明约 25 个直接依赖，相当克制；<code>drift</code> 与 <code>sqlite3</code> 被<b>精确钉住</b>并写明理由
      （sqlite3 的 native build hook 会进入移动端产物，升级必须在 Android/iOS job 上审）——
      这是本仓库依赖管理做得最好的一处。</p>
    </div>
  </div>

  <div class="tabpane" id="g3">
    <div class="panel">
      <h4>整体架构</h4>
      <div class="fig">
        <svg viewBox="0 0 900 470" role="img" aria-label="No Wave 客户端分层架构图">
          <defs>
            <marker id="ar" markerWidth="9" markerHeight="9" refX="7" refY="3" orient="auto">
              <path d="M0,0 L0,6 L7,3 z" fill="currentColor"/>
            </marker>
          </defs>
          <style>
            .bx{fill:var(--panel);stroke:var(--line);stroke-width:1.4;rx:8}
            .lb{font:600 13px -apple-system,system-ui,sans-serif;fill:var(--ink)}
            .sm{font:11px -apple-system,system-ui,sans-serif;fill:var(--muted)}
            .ar{stroke:var(--accent);stroke-width:1.6;fill:none;marker-end:url(#ar)}
            .ac{fill:var(--accent)}
            .gr{stroke:var(--accent);stroke-width:1.2;fill:none;stroke-dasharray:4 3}
          </style>
          <rect class="bx" x="18" y="14" width="240" height="52"/>
          <text class="lb" x="30" y="38">用户操作</text>
          <text class="sm" x="30" y="55">点按 / 输入 / 滚动</text>

          <rect class="bx" x="330" y="14" width="240" height="52"/>
          <text class="lb" x="342" y="38">Presentation</text>
          <text class="sm" x="342" y="55">features/*/presentation/</text>

          <rect class="bx" x="642" y="14" width="240" height="52"/>
          <text class="lb" x="654" y="38">Bloc / Cubit</text>
          <text class="sm" x="654" y="55">状态机</text>

          <rect class="bx" x="330" y="110" width="240" height="52"/>
          <text class="lb" x="342" y="134">Usecase</text>
          <text class="sm" x="342" y="151">一个动作 · Either&lt;Failure,T&gt;</text>

          <rect class="bx" x="330" y="206" width="240" height="52"/>
          <text class="lb" x="342" y="230">Repository</text>
          <text class="sm" x="342" y="247">唯一把异常翻译成 Failure 的地方</text>

          <rect class="bx" x="330" y="302" width="240" height="52"/>
          <text class="lb" x="342" y="326">Datasource</text>
          <text class="sm" x="342" y="343">远端 REST / 本地 SQLite</text>

          <rect class="bx" x="642" y="206" width="240" height="52"/>
          <text class="lb" x="654" y="230">lib/core/</text>
          <text class="sm" x="654" y="247">HTTP·会话·存储·主题·l10n·令牌</text>

          <rect class="bx" x="642" y="302" width="240" height="52"/>
          <text class="lb" x="654" y="326">lib/di/ + lib/router/</text>
          <text class="sm" x="654" y="343">依赖注册 · 路由与地址常量</text>

          <rect class="bx" x="330" y="398" width="240" height="52"/>
          <text class="lb" x="342" y="422">no-wave API / SQLite</text>
          <text class="sm" x="342" y="439">外部边界</text>

          <path class="ar" d="M258 40 H322"/><path class="ar" d="M450 66 V104"/>
          <path class="ar" d="M450 162 V200"/><path class="ar" d="M450 258 V296"/>
          <path class="ar" d="M450 354 V392"/>
          <path class="ar" d="M762 66 V200"/>
          <path class="ar" d="M762 258 V296"/>
          <path class="gr" d="M138 14 V180 H324 V206"/>
          <text class="sm" x="30" y="200">依赖只能向</text><text class="sm" x="30" y="214">右下方向</text>
          <text class="sm" x="30" y="240">core 不得反向</text><text class="sm" x="30" y="254">依赖 feature</text>
        </svg>
      </div>
      <h4>5 条核心流程</h4>
      <ol>
        <li><b>冷启动</b>：<code>main.dart</code> → <code>app.dart</code> → <code>lib/boot/</code>：打开 SQLite（带启动期占用重试）→ 恢复会话（≤3s）→ 恢复语言（≤2s）→ 拉起「墨色幕布」→ 路由就绪。幕布最短 1.4s、最长 4.5s bail。</li>
        <li><b>读一篇新文章</b>：Feed <code>blog_bloc</code> → <code>GetAllBlogs</code> → Repository → Datasource → <code>NowaveApiClient</code>（拆 <code>{data:…}</code> 信封）→ 阅读页 <code>BlogViewerCubit</code> → 正文由 <code>markdown_renderer.dart</code> 自己渲染（<b>从不构建或执行 HTML</b>）。同时写本地阅读历史。</li>
        <li><b>写一篇并发布</b>：<code>editor_session_coordinator.dart</code>（526 行，拆成 3 个 mixin）→ 正文 2 秒防抖自动存本地草稿 → 发布时先上传封面并把 <code>cover_url</code> 落盘 → <code>POST /articles</code> 带 <code>Idempotency-Key</code> → 服务端用<b>条件写</b>（version）防覆盖 → 冲突弹「版本冲突复核」。离线则进发布队列，按 1/5/15/60/180 分钟退避重试。</li>
        <li><b>离线阅读</b>：Feed 拉到的文章写进 SQLite（上限 500 行）→「离线书库」做<b>有界本地全文检索</b>（按后端与内容语言隔离）→ 阅读页读缓存并标注来源。</li>
        <li><b>诊断</b>：<code>AppLogger</code> 把失败记进进程内有界缓冲（24 小时窗口）→ 用户在「关于 → 诊断」手动查看 / 复制 / 导出（脱敏）→ 交给系统分享面板。<b>应用没有任何遥测。</b></li>
      </ol>
      <h4>关键设计决策与代价</h4>
      <div class="tw"><table>
        <thead><tr><th>决策</th><th>理由</th><th>代价</th></tr></thead><tbody>
        <tr><td>无遥测</td><td>隐私优先</td><td>排障链路更长；#364/#365 需要人工</td></tr>
        <tr><td>本地优先 + 认证隔离</td><td>没后端也能写（<code>/local</code> 路由）</td><td>两套内容源路径要维护（ADR 0004）</td></tr>
        <tr><td>单一 <code>launchUrl</code> 门</td><td>服务端可控地址只有一个出口</td><td>每加一个外链都要改这一个文件</td></tr>
        <tr><td>条件写 + 幂等键</td><td>不覆盖别处的修改；重试不产生重复文章</td><td>后端必须支持，否则功能降级（#364 待验）</td></tr>
        <tr><td>设计令牌 + 零容忍守卫</td><td>界面统一</td><td>初期迁移成本高；<b>扫描面不全时会产生「假绿」（F-010）</b></td></tr>
        <tr><td>Isar → Drift/SQLite</td><td>Isar 上游停止维护</td><td>迁移写在 ADR 0002/0006/0007</td></tr>
        </tbody></table></div>
      <h4>配置体系</h4>
      <div class="tw"><table>
        <thead><tr><th>配置</th><th>来源</th><th>必填</th></tr></thead><tbody>
        <tr><td><code>API_BASE_URL</code></td><td><code>env.json</code> → <code>--dart-define-from-file</code>（编译期常量）</td><td>否（留空 = local-only 模式）</td></tr>
        <tr><td><code>WEB_BASE_URL</code></td><td>同上</td><td>否（留空则站点相对资源/头像显示中性占位）</td></tr>
        <tr><td>时长 / 超时 / 退避</td><td><code>lib/core/config/app_durations.dart</code></td><td>—</td></tr>
        <tr><td>页大小 / 上限</td><td><code>lib/core/config/app_limits.dart</code>（<b>但 26 个同类常量仍在外面，F-008</b>）</td><td>—</td></tr>
        <tr><td>路由地址</td><td><code>lib/router/route_paths.dart</code></td><td>—</td></tr>
        <tr><td>主题 / 语言偏好</td><td>本机 SQLite <code>metadata</code> 表</td><td>—</td></tr>
        </tbody></table></div>
      <h4>最容易踩坑的地方</h4>
      <ol>
        <li><b><code>lib/core</code> 不得依赖 <code>lib/features</code></b> —— CI 直接红。</li>
        <li><b>不要在页面里写数字</b> —— 但守卫只看 5 种写法（<code>Icon(size:)</code> 能混过去，F-010）。</li>
        <li><b>不要写 <code>context.push('/xxx')</code></b> —— 必须走 <code>RoutePaths</code>。</li>
        <li><b>不要新建 <code>TextButton</code> / <code>AlertDialog</code></b> —— 走 <code>NoWaveButton</code>。</li>
        <li><b>不要改覆盖率下限</b>；<b>不要让 <code>init_dependencies.dart</code> 超过 150 行</b>；<b>不要碰 <code>belog</code> 开头的兼容标识</b>。</li>
      </ol>
    </div>
  </div>

  <div class="tabpane" id="g4">
    <div class="panel">
      <div class="note"><b>验证状态：</b>本次评审环境<b>没有 Flutter / Dart SDK</b>。下方标注 ⚠️ <b>未验证</b> 的是依据仓库脚本与 CI 配置的静态推断；
      标注 ✅ 的，是本次评审<b>实际执行并观察到成功退出</b>的。</div>
      <h4>环境要求</h4>
      <div class="tw"><table>
        <thead><tr><th>项</th><th>要求</th><th>依据</th></tr></thead><tbody>
        <tr><td>Flutter</td><td><b>3.47.8 严格锁定</b></td><td><code>tool/flutter_version.txt</code>、<code>ci.yml</code></td></tr>
        <tr><td>Dart</td><td>&gt;=3.10.0 &lt;4.0.0</td><td><code>pubspec.yaml</code></td></tr>
        <tr><td>JDK</td><td>17</td><td><code>ci.yml</code> 的 setup-java</td></tr>
        <tr><td>外部账号与密钥</td><td><b>无</b>（客户端不嵌入任何密钥）</td><td><code>lib/core/secrets/app_secrets.dart</code></td></tr>
        <tr><td>后端</td><td>可选的 no-wave 部署（不配也能用本地文章库）</td><td>README「快速开始」</td></tr>
        </tbody></table></div>
      <h4>本地开发（照做即可）</h4>
      <div class="codebox"><pre class="md" id="code-local"># 1. 配置（Windows 用 copy，macOS/Linux 用 cp）
cp env.example.json env.json
#    API_BASE_URL = 你的 no-wave API origin（不带 /api/v1、不带路径、不带凭据）
#    Android 模拟器访问宿主机用 http://10.0.2.2:端口
#    WEB_BASE_URL 可留空
#    提示：env.json 会编译进应用，绝不要放秘密。

# 2. 依赖
flutter pub get

# 3. 运行
flutter run --debug --dart-define-from-file=env.json

# 4. 测试与检查
flutter analyze --fatal-infos
flutter test --coverage
dart format --output=none --set-exit-if-changed &lt;改动的文件&gt;</pre>
      <button class="btn" data-copy="text" data-target="code-local">复制上面这段命令</button></div>
      <p><b>一键脚本：</b>Windows 双击 <code>scripts\run_android.cmd</code>；macOS <code>./scripts/run_ios.sh</code>。首次会提示输入 API origin 并生成 <code>env.json</code>。</p>
      <p><b>启动成功的标志：</b>看到「墨色幕布」（纸墨两色、6 竖列、计数器 000→100）→ 进入 Feed。
      若 <code>API_BASE_URL</code> 为空，会直接进入 <code>/local</code> 本机文章库（<b>这是正常的 local-only 模式</b>，不是错误）。</p>
      <h4>仓库自带门禁（本次实跑，全过）✅</h4>
      <pre class="md">bash tool/ci/check_doc_claims.sh            → 通过
python3 tool/ci/check_ci_tooling.py         → 通过
python3 tool/ci/check_core_dependencies.py  → 通过
bash tool/ci/validate_agent_contract.sh      → 通过
python3 -m unittest discover -s scripts/tests -p 'test_*.py'  → 34 项全过
python3 -m unittest discover -s tool/ci -p 'test_check*.py'    → 86 项全过
python3 -m unittest discover -s tool/release -p 'test_*.py'   → 16 项全过</pre>
      <p>⚠️ <b>未验证：</b><code>flutter pub get</code> / <code>flutter analyze</code> / <code>flutter test</code> / <code>flutter build apk</code>（无 Flutter SDK）。</p>
      <h4>构建与生产部署</h4>
      <ol>
        <li>合并到 <code>main</code>。</li>
        <li>Actions → <b>Build personal mobile packages</b> → 手动触发。</li>
        <li>选 <code>target</code>（ios / android / both）、填 <code>api_base_url</code> / <code>web_base_url</code>、选 Android 的 <code>personal</code>（自己的稳定签名 key）或 <code>debug</code>、按需填 <code>build_number</code>。</li>
        <li>下载 Artifacts（外层 ZIP 里才是真正的 <code>.ipa</code> / <code>.apk</code>）。<code>SHA256SUMS.txt</code> 核对完整性，<code>BUILD-INFO.txt</code> 记录提交与版本。保留 30 天。</li>
        <li>iOS 的 IPA 需用 AltStore Classic 以个人 Apple ID 重签。</li>
      </ol>
      <p><b>正式发布：</b><code>.github/workflows/release.yml</code>（tag 触发），门禁含 tag 必须在 main、必须走 <code>production</code> environment、application ID / 证书指纹 / API origin 必须显式提供。</p>
      <p><b>回滚：</b>Android 与 iOS 都是版本码单调递增的安装模型，回滚 = 用<b>更高版本码</b>重发旧内容包。⚠️ 未验证（未做真实发布演练，见 #368）。</p>
      <h4>升级、数据迁移与备份</h4>
      <ul>
        <li>本地 schema 当前为 <b>v23</b>（与 <code>docs/sqlite-storage.md</code> 的版本表逐级比对一致；CI 有专门的门在守）。</li>
        <li>迁移原则：<code>onUpgrade</code> 阶梯里每个版本都必须在文档表里有一行；被移除的步骤须写明「dropped in vN」。</li>
        <li>不做破坏性迁移：不删草稿、不清偏好；旧数据孤儿保留并可只读导出。</li>
        <li><b>没有内建的完整备份</b>：本机文章库「整库导出」成一个文件；「数据导出」是资料 + 最多 100 篇作品的<b>部分文字</b> JSON。<b>两者都不是可恢复的完整备份。</b></li>
      </ul>
      <h4>常见启动与部署错误排查</h4>
      <div class="tw"><table>
        <thead><tr><th>现象</th><th>可能原因</th><th>解决办法</th></tr></thead><tbody>
        <tr><td><code>flutter pub get</code> 报 <code>wrong content-hash</code></td><td>Pub 镜像与 <code>pubspec.lock</code> 不符</td><td><b>不要</b>改锁文件哈希或关校验；<code>run_android.cmd</code> 会自动重试官方源。⚠️ 该文档段落引用的 workflow 名是错的（F-017），以本页为准</td></tr>
        <tr><td>版本求解失败（sqlite3/hooks/record_use/meta）</td><td>SDK 太旧</td><td>升级 SDK；<b>不要</b>降低 <code>sqlite3: ^3.9.2</code> 下限</td></tr>
        <tr><td>白屏 / 卡在幕布</td><td>后端不可达，或启动期存储被占</td><td>幕布最多 4.5 秒后 bail，之后应显示应用自己的错误态</td></tr>
        <tr><td>「无法连接到网络」</td><td>API 地址设备访问不到</td><td>Android 模拟器用 <code>http://10.0.2.2:端口</code>；真机用局域网 IP</td></tr>
        <tr><td>明文 HTTP 被拒</td><td>Android 9+ 默认禁明文</td><td>仓库有 debug 变体的网络策略开关（<code>tool/ci/check_android_debug.sh</code> 会检查）</td></tr>
        <tr><td>找不到 <code>flutter-test.yml</code></td><td><b>文档错误</b>，该文件从未存在</td><td>见 F-017；真实的是 <code>.github/workflows/ci.yml</code></td></tr>
        </tbody></table></div>
    </div>
  </div>

  <div class="tabpane" id="g5">
    <div class="panel">
      <h4>快速上手（5 分钟）</h4>
      <ol>
        <li>装好 App（见「部署指南」页）。</li>
        <li>首次打开：<b>不用登录也能用</b> —— 直接进入「本机文章库」写稿。要读服务器上的文章，再登录。</li>
        <li>想读别人的博客：登录 → 首页 Feed。</li>
        <li>想写：右下角「+」→ 写标题和正文 → 「发布」。离线时会进发布队列，有网后自动重试。</li>
      </ol>
      <h4>核心功能怎么用</h4>
      <div class="tw"><table>
        <thead><tr><th>想做的事</th><th>步骤</th><th>注意</th></tr></thead><tbody>
        <tr><td>写一篇并发布</td><td>右下角「+」或个人中心「撰写新文章」→ 标题（必填）+ 正文（必填）→ 可选封面 / 标签 / 分类 → 「发布」</td><td>正文是 Markdown；封面可选；离线进队列自动重试（1/5/15/60/180 分钟）</td></tr>
        <tr><td>读一篇</td><td>Feed 点一篇 → 阅读页（长文目录、字号 5 档、朗读、分享、收藏、点赞）</td><td>读完有「文末小方块」标记；阅读历史在个人中心</td></tr>
        <tr><td>离线读</td><td>Feed 拉过的文章自动进本地缓存（最多 500 篇）→ 搜索页 →「离线书库」</td><td>有界检索，不是全库索引</td></tr>
        <tr><td>评论 / 回复 / 编辑</td><td>文章文末评论区；纯文本；可嵌套回复；已发评论可编辑</td><td>离线时评论留在本机（按账号隔离），有网后重发</td></tr>
        <tr><td>管理分类目录（编辑者）</td><td>个人中心 →「分类目录维护」→ 新建 / 删除</td><td>页面写明「这是目录的一页，不是目录的全部」——目录是分页的</td></tr>
        <tr><td>整理精选书架（编辑者）</td><td>个人中心 →「精选书架」→ 增删、上下移 → 保存</td><td>整份覆盖；保存前二次确认；页面会写明「可能是算法回退的默认列表」</td></tr>
        <tr><td>导出我的数据</td><td>个人中心 → 导出（JSON，交系统分享面板）</td><td>⚠️ <b>不是完整备份</b>：最多 100 篇、正文只是部分文字</td></tr>
        <tr><td>本机文章库（不登录也能用）</td><td>列表页右上角：<code>ios_share</code> 导出整个库，<code>file_download</code> 从文件整库导入</td><td>⚠️ 导入<b>只认 backup</b>、<b>整库替换</b>、不能挑篇</td></tr>
        </tbody></table></div>
      <h4>常见场景</h4>
      <div class="tw"><table>
        <thead><tr><th>场景</th><th>怎么做</th></tr></thead><tbody>
        <tr><td>地铁里写稿</td><td>直接进「本机文章库」，不登录也行；写完导出文件，回家导入</td></tr>
        <tr><td>换手机</td><td>本机文章库导出 → 传到新手机 → 导入（整库替换）</td></tr>
        <tr><td>服务端改了我的文章</td><td>保存时提示「版本冲突」，复核最新内容再决定，不会覆盖</td></tr>
        <tr><td>一直显示「离线」</td><td>检查 API 地址；Android 模拟器用 <code>10.0.2.2</code></td></tr>
        <tr><td>评论发不出去</td><td>离线时评论留在本机（按账号隔离），有网后重发</td></tr>
        </tbody></table></div>
      <h4>常见问题</h4>
      <div class="tw"><table>
        <thead><tr><th>现象</th><th>说明</th></tr></thead><tbody>
        <tr><td>头像不显示</td><td><code>WEB_BASE_URL</code> 没配时，站点相对头像显示中性占位（<b>不会</b>从 API 地址猜）</td></tr>
        <tr><td>分享出去的链接打不开</td><td>需要 <code>WEB_BASE_URL</code>；通用链接还需服务器托管关联文件（#367）</td></tr>
        <tr><td>私信角标数字偏小</td><td>那是<b>最近若干会话</b>的近似值，不是全信箱总数（F-012）</td></tr>
        <tr><td>分类列表看起来不完整</td><td>目录是分页的，页面已写明「这是目录的一页」</td></tr>
        <tr><td>朗读没有声音</td><td>依赖系统语音引擎，设备需装对应语言包</td></tr>
        </tbody></table></div>
      <h4>已知限制</h4>
      <ul>
        <li>没有举报 / 屏蔽功能（等后端）。</li>
        <li>通用链接 / App Links 未配置（#367）。</li>
        <li>数据导出不是完整备份；本机库导入只认 backup 且整库替换。</li>
        <li>离线书库是有界检索，不是全库索引。</li>
        <li>真机无障碍（读屏 / 最大字号）尚未验收（#365）。</li>
        <li>部分文章正文若无法用 Markdown 无损表示，只能到网页端编辑。</li>
      </ul>
    </div>
  </div>

  <div class="tabpane" id="g6">
    <div class="panel">
      <h4>加一个新功能的标准流程</h4>
      <ol>
        <li><b>先检索，再动手</b>（防重复实现）—— 见下面的检查清单。</li>
        <li><b>选层</b>：UI → <code>features/&lt;f&gt;/presentation/</code>；业务规则 → <code>domain/</code>；IO → <code>data/</code>；通用设施 → <code>lib/core/</code>。</li>
        <li><b>写实体与端口</b>（domain）：纯 Dart，不带 Flutter 类型。</li>
        <li><b>写实现</b>（data）：异常在这里翻译成 <code>Failure</code>。</li>
        <li><b>写 UseCase</b>：一个动作一个类，输出 <code>Either&lt;Failure,T&gt;</code>。</li>
        <li><b>写 Bloc</b>：页面级，随页面创建销毁。</li>
        <li><b>注册依赖</b>：<code>lib/di/&lt;feature&gt;_module.dart</code> + <code>lib/di/app_modules.dart</code> + <code>test/unit/di/app_modules_test.dart</code> 加一行。</li>
        <li><b>加路由</b>：地址写进 <code>lib/router/route_paths.dart</code>，<b>页面不写 <code>context.push('/…')</code></b>。</li>
        <li><b>加文案</b>：写进 <code>app_zh.arb</code> 与 <code>app_en.arb</code> <b>两个</b>目录。</li>
        <li><b>写测试</b>：至少一条单元 + 一条 widget。</li>
        <li><b>跑检查</b>（见下）。</li>
        <li><b>提 PR</b>：分支名 <code>fix|feat|chore/issue-N-&lt;短描述&gt;</code>，PR 里写清「跑了什么命令、结果、什么没跑」。</li>
      </ol>
      <h4>开发前检查清单（可直接贴进 PR 模板）</h4>
      <div class="grid2">
        <div class="panel"><h4>防重复实现</h4><ul>
          <li>先搜 <code>lib/core/utils/</code>、<code>lib/core/common/widgets/</code>、<code>lib/core/design/components/</code>、<code>lib/core/config/</code> 有没有现成的</li>
          <li>搜 <code>lib/features/*/domain/usecase*</code>：这个动作是不是已经有了？</li>
          <li>搜同义的 bloc：别的 feature 是不是已经做过同一件事？</li>
        </ul></div>
        <div class="panel"><h4>防硬编码</h4><ul>
          <li>页面里没有数字字面量（间距/圆角/字号/图标尺寸/透明度/点击区）</li>
          <li>新数值是否该进 <code>design_tokens.dart</code> / <code>app_limits.dart</code> / <code>app_durations.dart</code>？</li>
          <li>注意：守卫<b>只看 5 种写法</b>，<code>Icon(size:)</code>、<code>Size(w,h)</code>、<code>withAlpha()</code>、<code>Divider(thickness:)</code> 会漏</li>
        </ul></div>
        <div class="panel"><h4>防风格不统一</h4><ul>
          <li>业务动作是 <code>NoWaveButton</code>（不是 <code>TextButton</code>/<code>FilledButton</code>）</li>
          <li>确认框是 <code>showNoWaveConfirmDialog</code>（不是 <code>AlertDialog</code>）</li>
          <li>新组件已进 <code>docs/design-system.md</code> 的组件表</li>
          <li>文案走 <code>context.l10n</code>，不写死</li>
        </ul></div>
        <div class="panel"><h4>防文档过期</h4><ul>
          <li>改了行为就改对应文档，并更新状态头「最后核对：日期 @ commit」</li>
          <li>文档里引用的文件路径都存在</li>
          <li>README 功能表与 <code>docs/features.md</code> 同步更新</li>
        </ul></div>
      </div>
      <h4>提交前</h4>
      <pre class="md">dart format --output=none --set-exit-if-changed &lt;每个改动的 .dart 文件&gt;
flutter analyze --fatal-infos
flutter test --coverage
flutter build apk --release        # 涉及原生改动时</pre>
      <h4>入口文档建议</h4>
      <div class="tw"><table>
        <thead><tr><th>文档</th><th>现状</th><th>建议</th></tr></thead><tbody>
        <tr><td><code>README.md</code></td><td>良好，是入口</td><td><b>补「本机文章库」一行</b>（F-019）</td></tr>
        <tr><td><code>AGENTS.md</code></td><td>优秀，工程合同</td><td>加一句「守卫扫描面有限，<code>Icon(size:)</code> 目前不被拦截」（F-010）</td></tr>
        <tr><td><code>ARCHITECTURE.md</code></td><td><b>不存在</b></td><td>新建 = 目录导览 + 5 条核心流程 + 公共模块索引（B-005）</td></tr>
        <tr><td><code>docs/architecture.md</code></td><td>讲分层与数据流</td><td>加「公共模块索引」一节（B-005）</td></tr>
        <tr><td><code>docs/README.md</code></td><td>索引完整</td><td>修 F-018 那行；加类别与核对日期列（F-021）</td></tr>
        </tbody></table></div>
    </div>
  </div>

  <div class="tabpane" id="g7">
    <div class="panel">
      <h4>术语表</h4>
      <div class="tw"><table>
        <thead><tr><th>术语</th><th>一句话解释</th></tr></thead><tbody>
        <tr><td>no-wave</td><td>本项目配套的自托管博客后端（Node + TypeScript），另一个仓库</td></tr>
        <tr><td>ADR</td><td>架构决策记录；本仓库有 12 条，记录「为什么这么做」</td></tr>
        <tr><td>设计令牌 design token</td><td>设计系统的「常量表」：间距、圆角、字号、颜色、动效都从这里读，页面不自己写数字</td></tr>
        <tr><td>守卫测试 guard test</td><td>一种「扫描源码、发现违规就红」的测试。本仓库有约 30 个</td></tr>
        <tr><td>冻结预算 frozen budget</td><td>守卫里的一张表：记着「这个文件现在有多少处违规」，只许降不许升</td></tr>
        <tr><td>单一归宿</td><td>同一个数值只在一个地方定义，别处都引用它</td></tr>
        <tr><td>Either&lt;Failure,T&gt;</td><td>fpdart 的「二选一」：要么拿到数据，要么拿到一个带错误码的失败</td></tr>
        <tr><td>Failure</td><td>统一错误模型；带稳定 code，界面按 code 本地化，不直接显示异常原文</td></tr>
        <tr><td>Usecase</td><td>一个业务动作（例如「按标签浏览」），把参数变成 <code>Either&lt;Failure,T&gt;</code></td></tr>
        <tr><td>Bloc / Cubit</td><td>flutter_bloc 的状态管理单元；Bloc 处理事件，Cubit 直接暴露方法</td></tr>
        <tr><td>session fence 账号围栏</td><td>每次写操作带上的「我是谁 + 第几代会话」标记，防止响应落到别的账号</td></tr>
        <tr><td>条件写 conditional write</td><td>带版本号的写入：服务端发现版本变了就拒绝，而不是覆盖</td></tr>
        <tr><td>幂等键 idempotency key</td><td>一个请求的唯一标识；重发同一个键，服务端不会创建第二份</td></tr>
        <tr><td>nowave:// 深链</td><td>自定义 scheme 的应用内跳转，如 <code>nowave://article/&lt;slug&gt;</code></td></tr>
        <tr><td>App Links / Universal Links</td><td>让 <code>https://</code> 链接直接打开 App，需服务器托管关联文件 + 原生配置</td></tr>
        <tr><td>local-only 模式</td><td>没配 API 地址时的模式：只有本机文章库，没有网络客户端</td></tr>
        <tr><td>localAutosaveDebounce / editorAutoSave</td><td>前者 800ms（Local 编辑器），后者 2 秒（服务器编辑器）—— 两个不同的自动保存节奏</td></tr>
        </tbody></table></div>
      <h4>「我最该搞清楚的 10 个问题」</h4>
      <ol>
        <li><b>这个 App 现在到底能干什么？</b>能读、能写、能离线读、能评论、能导出。<b>没做</b>的是举报屏蔽、通用链接、生产签名与真机无障碍验收。</li>
        <li><b>它需要我的服务器吗？</b>不需要也能用——不配 API 地址就直接进入本机文章库写稿。</li>
        <li><b>代码是 AI 写的，我能信吗？</b>可以信到「工程质量高」这一层（1101 提交、6 关 CI、85% 覆盖门禁、30+ 守卫、12 条 ADR、每处关键决策都有注释解释为什么）；<b>不能</b>信到「已在真实环境验证」这一层。</li>
        <li><b>我该从哪里开始读代码？</b>README → docs/README.md → AGENTS.md → docs/architecture.md → 挑一个 feature 顺着 UI → Bloc → Usecase → Repository → Datasource 读一遍。</li>
        <li><b>最容易改坏的地方？</b>① core 反向依赖 feature；② 页面写数字；③ 页面写路由地址；④ 改 <code>belog</code> 兼容标识；⑤ 降覆盖率下限。前四条有 CI 门禁。</li>
        <li><b>为什么 Dart 包名还叫 belog？</b>为了不破坏构建与已有本机数据（<code>belog.sqlite</code>）。产品名是 No Wave，包名是历史包袱。</li>
        <li><b>以后谁来维护？</b>仓库为 AI Agent 做了充分准备；人只需做决策：产品取舍、密钥、域名、真机验收。</li>
        <li><b>我改了代码怎么知道没改坏？</b><code>dart format</code> + <code>flutter analyze --fatal-infos</code> + <code>flutter test --coverage</code>，和 CI 完全一样。本次评审实跑：<b>136 个 Python 门禁测试全过</b>，文档与分层契约目前自洽。</li>
        <li><b>文档准不准？</b>整体非常准（62 份全带状态头、CI 有门禁），但本次发现 <b>3 处漂移</b>（F-017 / F-018 / F-019）。判断标准：<b>代码 &gt; 活文档 &gt; 归档快照</b>。</li>
        <li><b>最大的风险是什么？</b>不是代码，是<b>验收</b>。#364 / #365 / #367 / #368 四条都只有 owner 能做，而它们决定这个 App 能否真正交付给用户。</li>
      </ol>
      <h4>需要你或开发者澄清的问题</h4>
      <div class="tw"><table>
        <thead><tr><th>#</th><th>问题</th><th>影响</th></tr></thead><tbody>
        <tr><td>1</td><td>「本机文章库」是否应出现在 README 的正式功能表里？（本次评审认为应该）</td><td>F-019</td></tr>
        <tr><td>2</td><td>私信角标是近似值、通知角标是精确值——界面上要不要区分？</td><td>F-012</td></tr>
        <tr><td>3</td><td><code>Divider(height: 1)</code> 的「占位高 1」是有意设计还是顺手写的？</td><td>F-009</td></tr>
        <tr><td>4</td><td>本机文章库的导入是否要支持按篇挑选？（当前是整库替换）</td><td>F-019 / 用户手册</td></tr>
        <tr><td>5</td><td>是否要引入像素级 golden 视觉回归？</td><td>B-004</td></tr>
        <tr><td>6</td><td><code>AppThemeModePresentation</code> 是保留给未来的设置页，还是删掉？</td><td>F-016</td></tr>
        <tr><td>7</td><td>#377 / #381 的代码已全部落地，只差真实部署点一次 —— 由谁执行、何时执行？</td><td>已有 issue</td></tr>
        <tr><td>8</td><td>标签页与分类页合并后，「分类不存在」与「分类存在但没文章」仍要保持两个状态吗？（本次评审认为要）</td><td>F-011</td></tr>
        </tbody></table></div>
    </div>
  </div>
</section>

<section id="focus">
  <h2>重点五类：系统性扫描结果</h2>
  <p class="sub">每类都给出：现状结论 → 证据与对比表 → 整改路线 → 预防机制。</p>
  {focus_html}
</section>

<section id="dims">
  <h2>常规评审维度</h2>
  <div class="grid2">{dim_html}</div>
</section>

<section id="issues">
  <h2>全部问题清单（{total_issues} 条）</h2>
  <p class="sub">F-001 ~ F-022 是<b>现存问题</b>；B-001 ~ B-006 是<b>未来优化方向与最佳实践建议</b>（与现存问题严格区分）。
  每条可展开查看完整证据，并提供「一键预填充」「复制标题」「复制正文」三个按钮。</p>
  <div class="filters">
    <label>严重程度 <select id="fSev"><option value="">全部</option><option value="P0">P0</option><option value="P1">P1</option><option value="P2">P2</option><option value="P3">P3</option></select></label>
    <label>类别 <select id="fCat"><option value="">全部</option></select></label>
    <label>类型 <select id="fKind"><option value="">全部</option></select></label>
    <input id="fText" type="search" placeholder="搜索标题 / 编号 / 关键词…" aria-label="搜索问题">
    <span class="count" id="fCount"></span>
    <button class="btn" id="fReset">重置</button>
  </div>
  <div class="legend">
    <span class="chip-ok">一致 / 无问题</span>
    <span class="chip-warn">局部不一致</span>
    <span class="chip-bad">需收敛</span>
    <span>严重程度：P0 阻塞 · P1 高 · P2 中 · P3 低</span>
  </div>
  <div id="issueList">{issue_html}</div>
</section>

<section id="existing">
  <h2>已有 issues 核查结果</h2>
  <p class="sub">通过 <code>gh issue list</code> 拉取：<b>6 条 open</b> + 100 条 closed（近 3 个月），逐条对照当前代码判断状态。
  GitHub 无法用链接预填评论或直接关闭 issue，因此「关闭」「评论」都采用<b>打开 issue 链接 + 复制好评论文本</b>的方式。</p>
  <div class="stat">
    <div>建议关闭 <b>0</b></div>
    <div>部分完成 <b>2</b>（#377、#381）</div>
    <div>仍有效 <b>4</b>（#364、#365、#367、#368）</div>
    <div>重复或过时 <b>0</b>（另见评审全文「重复或过时」表）</div>
    <div>待确认 <b>0</b></div>
  </div>
  {existing_html}
</section>

<section id="road">
  <h2>整改路线图</h2>
  <p class="sub">按「立即处理 / 短期 / 中期 / 长期」四段排列，标注了依赖关系。</p>
  {road_html}
</section>

<section id="full">
  <h2>评审全文</h2>
  <p class="sub">完整的 Markdown 全文，可独立阅读。编号与本页、issues 完全一致。</p>
  <details class="mdwrap">
    <summary>展开 / 收起评审全文</summary>
    <div>
      <div class="actions">
        <button class="btn btn-primary" id="copyFull">一键复制全文</button>
        <button class="btn" id="toggleMd">显示为纯文本</button>
        <span class="hint">若复制被浏览器拒绝，可用下面的纯文本视图手动全选复制。</span>
      </div>
      <div class="mdrender" id="mdRender"></div>
      <pre class="md" id="mdPlain" style="display:none">（加载中…）</pre>
    </div>
  </details>
</section>

<section id="appendix">
  <h2>附录</h2>
  <div class="grid2">{appendix_html}</div>
</section>

<div class="footer">
  本报告由 Arena.ai 的 Agent Mode 生成于 2026-12-06，评审分支 <code>arena/cecaa323-flutter-blog</code>（基于 <code>main@274cdf74</code>）。
  所有结论都标注了文件路径、行号与事实依据；无法确认的部分在正文中标为「待确认」并写明了需要开发者回答的问题。
  Dart 侧结论均为静态分析（沙箱无 Flutter SDK）；Python 侧门禁为本次实跑结果。
</div>

</div>
<div class="toast" id="toast"></div>

<script>
const ISSUES = {issues_json};
const EXISTING = {existing_json};
const REVIEW_MD = {review_md_json};
const SEV = {sev_counts};
const CATS = {cats_json};
const KINDS = {kinds_json};

// ---- theme ----
const btn = document.getElementById('themeBtn');
let saved = null;
try { saved = localStorage.getItem('nw-theme'); } catch (e) {}
if (saved) document.documentElement.setAttribute('data-theme', saved);
function prefersDark() {
  try {
    return !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
  } catch (e) {
    return false;
  }
}
btn.addEventListener('click', () => {
  const cur = document.documentElement.getAttribute('data-theme');
  const isDark = cur ? cur === 'dark' : prefersDark();
  const next = isDark ? 'light' : 'dark';
  document.documentElement.setAttribute('data-theme', next);
  try { localStorage.setItem('nw-theme', next); } catch (e) {}
});

// ---- toast + copy ----
const toast = document.getElementById('toast');
let tt;
function say(msg) {
  toast.textContent = msg;
  toast.classList.add('on');
  clearTimeout(tt);
  tt = setTimeout(() => toast.classList.remove('on'), 1900);
}
async function copyText(text) {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch (e) {}
  try {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand('copy');
    document.body.removeChild(ta);
    return ok;
  } catch (e) { return false; }
}

document.addEventListener('click', async (ev) => {
  const b = ev.target.closest('button[data-copy]');
  if (!b) return;
  const kind = b.dataset.copy;
  let text = '';
  if (kind === 'title') text = (ISSUES[b.dataset.id] || {}).title || '';
  else if (kind === 'body') text = (ISSUES[b.dataset.id] || {}).body || '';
  else if (kind === 'existing') text = EXISTING[b.dataset.target.replace('ex-', '')] || '';
  else if (kind === 'text') {
    const t = document.getElementById(b.dataset.target);
    if (t) {
      // 先尝试直接复制文本；剪贴板被拒时退回「选中」，让用户手动 Ctrl/⌘+C。
      text = t.innerText || t.textContent || '';
      if (!text) {
        const r = document.createRange(); r.selectNode(t);
        const sel = getSelection(); sel.removeAllRanges(); sel.addRange(r);
        say('已选中命令，可直接 Ctrl/⌘+C 复制');
        return;
      }
    }
  }
  if (!text) { say('复制失败，请手动选择文本复制'); return; }
  const ok = await copyText(text);
  say(ok ? '已复制到剪贴板' : '复制失败，请手动选择文本复制');
});

document.getElementById('copyFull').addEventListener('click', async () => {
  const ok = await copyText(REVIEW_MD);
  say(ok ? '评审全文已复制（约 ' + REVIEW_MD.length + ' 字符）' : '复制失败，请展开下方纯文本手动全选复制');
});

// ---- tabs ----
document.querySelectorAll('.tabs button').forEach(t => {
  t.addEventListener('click', () => {
    document.querySelectorAll('.tabs button').forEach(x => x.setAttribute('aria-selected', 'false'));
    t.setAttribute('aria-selected', 'true');
    document.querySelectorAll('.tabpane').forEach(p => p.classList.remove('active'));
    document.getElementById(t.dataset.t).classList.add('active');
  });
});

// ---- filters ----
const cards = Array.from(document.querySelectorAll('#issueList .card'));
const fSev = document.getElementById('fSev');
const fCat = document.getElementById('fCat');
const fKind = document.getElementById('fKind');
const fText = document.getElementById('fText');
const fCount = document.getElementById('fCount');
CATS.forEach(c => { const o = document.createElement('option'); o.value = c; o.textContent = c; fCat.appendChild(o); });
KINDS.forEach(k => { const o = document.createElement('option'); o.value = k; o.textContent = k; fKind.appendChild(o); });
function apply() {
  const s = fSev.value, c = fCat.value, k = fKind.value, t = fText.value.trim().toLowerCase();
  let n = 0;
  cards.forEach(card => {
    const ok = (!s || card.dataset.sev === s)
      && (!c || card.dataset.cat === c)
      && (!k || card.dataset.kind === k)
      && (!t || (card.dataset.title + ' ' + card.dataset.id).toLowerCase().includes(t));
    card.style.display = ok ? '' : 'none';
    if (ok) n++;
  });
  fCount.textContent = '显示 ' + n + ' / ' + cards.length + ' 条';
}
[fSev, fCat, fKind].forEach(x => x.addEventListener('change', apply));
fText.addEventListener('input', apply);
document.getElementById('fReset').addEventListener('click', () => {
  fSev.value = ''; fCat.value = ''; fKind.value = ''; fText.value = ''; apply();
});
apply();

// ---- stats ----
const total = cards.length;
document.getElementById('stats').innerHTML =
  '<div>问题总数 <b>' + total + '</b></div>' +
  '<div>P0 阻塞 <b>' + (SEV.P0 || 0) + '</b></div>' +
  '<div>P1 高 <b>' + (SEV.P1 || 0) + '</b></div>' +
  '<div>P2 中 <b>' + (SEV.P2 || 0) + '</b></div>' +
  '<div>P3 低 <b>' + (SEV.P3 || 0) + '</b></div>' +
  '<div>现存问题 <b>' + (ISSUES ? Object.keys(ISSUES).filter(k => k[0] === 'F').length : 0) + '</b></div>' +
  '<div>优化建议 <b>' + (ISSUES ? Object.keys(ISSUES).filter(k => k[0] === 'B').length : 0) + '</b></div>';

// ---- full markdown ----
// Two views over the same source: a rendered one (readable) and a plain-text
// one (selectable, so the reader can copy when the clipboard API is blocked).
const mdPlain = document.getElementById('mdPlain');
const mdRender = document.getElementById('mdRender');

function esc(s) {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}
function inline(s) {
  // Code spans first: their contents must not be reinterpreted as emphasis.
  // Bold/italic markers must not be preceded or followed by a word char, a
  // slash or a star, otherwise a glob like `lib/features/**` renders as bold.
  return esc(s)
    .replace(/`([^`]+)`/g, '<code>$1</code>')
    .replace(/(^|[^\w*\/])([\*_]{2})(?=\S)([\s\S]+?)(?<=\S)\2(?![\w*\/])/g, '$1<strong>$3</strong>')
    .replace(/(^|[^\w*\/])\*(\S[^*\n]*?\S)\*(?![\w*\/])/g, '$1<em>$2</em>')
    .replace(/\[([^\]]+)\]\(([^)]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>');
}
// A small renderer: headings, lists, tables, fenced code, quotes, rules.
function renderMd(src) {
  const lines = src.split('\n');
  const out = [];
  let i = 0;
  const inline_ = (t) => inline(t);
  while (i < lines.length) {
    const line = lines[i];
    if (/^```/.test(line)) {
      const buf = [];
      i++;
      while (i < lines.length && !/^```/.test(lines[i])) { buf.push(lines[i]); i++; }
      i++;
      out.push('<pre class="mdcode">' + esc(buf.join('\n')) + '</pre>');
      continue;
    }
    if (/^\s*$/.test(line)) { i++; continue; }
    if (/^\|/.test(line) && i + 1 < lines.length && /^\|[\s:|-]+\|?\s*$/.test(lines[i + 1])) {
      const cells = (r) => r.trim().replace(/^\||\|$/g, '').split('|').map((c) => c.trim());
      const head = cells(line);
      i += 2;
      const body = [];
      while (i < lines.length && /^\|/.test(lines[i])) { body.push(cells(lines[i])); i++; }
      out.push('<div class="tw"><table><thead><tr>' +
        head.map((h) => '<th>' + inline_(h) + '</th>').join('') +
        '</tr></thead><tbody>' +
        body.map((r) => '<tr>' + r.map((c) => '<td>' + inline_(c) + '</td>').join('') + '</tr>').join('') +
        '</tbody></table></div>');
      continue;
    }
    const h = /^(#{1,6})\s+(.*)$/.exec(line);
    if (h) { out.push('<h' + h[1].length + '>' + inline_(h[2]) + '</h' + h[1].length + '>'); i++; continue; }
    if (/^>\s?/.test(line)) {
      const buf = [];
      while (i < lines.length && /^>\s?/.test(lines[i])) { buf.push(lines[i].replace(/^>\s?/, '')); i++; }
      out.push('<blockquote>' + renderMd(buf.join('\n')) + '</blockquote>');
      continue;
    }
    if (/^([-*_])\1{2,}\s*$/.test(line)) { out.push('<hr>'); i++; continue; }
    if (/^\s*[-*+]\s+/.test(line)) {
      // A list item may wrap onto indented continuation lines. Join them into
      // one item before inlining, so emphasis spanning a line break survives.
      const items = [];
      while (i < lines.length && (/^\s*[-*+]\s+/.test(lines[i]) || /^\s{2,}\S/.test(lines[i]))) {
        if (/^\s*[-*+]\s+/.test(lines[i])) {
          items.push(lines[i].replace(/^\s*[-*+]\s+/, ''));
        } else if (items.length) {
          items[items.length - 1] += ' ' + lines[i].trim();
        } else {
          items.push(lines[i].trim());
        }
        i++;
      }
      out.push('<ul>' + items.map((b) => '<li>' + inline_(b) + '</li>').join('') + '</ul>');
      continue;
    }
    if (/^\s*\d+\.\s+/.test(line)) {
      const items = [];
      while (i < lines.length && (/^\s*\d+\.\s+/.test(lines[i]) || /^\s{2,}\S/.test(lines[i]))) {
        if (/^\s*\d+\.\s+/.test(lines[i])) {
          items.push(lines[i].replace(/^\s*\d+\.\s+/, ''));
        } else if (items.length) {
          items[items.length - 1] += ' ' + lines[i].trim();
        } else {
          items.push(lines[i].trim());
        }
        i++;
      }
      out.push('<ol>' + items.map((b) => '<li>' + inline_(b) + '</li>').join('') + '</ol>');
      continue;
    }
    const buf = [];
    while (i < lines.length && !/^\s*$/.test(lines[i]) && !/^(#{1,6}\s|```|\||>|[-*+]\s|\d+\.\s)/.test(lines[i])) {
      buf.push(lines[i]);
      i++;
    }
    if (buf.length) out.push('<p>' + inline_(buf.join(' ')) + '</p>');
    else i++;
  }
  return out.join('\n');
}

mdRender.innerHTML = renderMd(REVIEW_MD);
mdPlain.textContent = REVIEW_MD;
let asText = false;
function setView(text) {
  asText = text;
  mdRender.style.display = text ? 'none' : '';
  mdPlain.style.display = text ? '' : 'none';
  document.getElementById('toggleMd').textContent = text ? '切换渲染视图' : '切换纯文本视图';
}
setView(false);
document.getElementById('toggleMd').addEventListener('click', () => setView(!asText));
</script>
</body>
</html>
"""


def write_clean(path, text):
    """写文件前把「只有空白字符的行」清成空行。

    HTML 模板是缩进的多行字符串，拼接后很容易留下只含空格的空行。浏览器
    不在乎，但 `git diff --check` 会把它们报成 trailing whitespace，于是 CI
    的空白检查在评审产物上失败。只清空白行、不动有内容的行，所以 Markdown
    的「行尾两空格 = 换行」语义不受影响。
    """
    cleaned = "\n".join("" if line.strip() == "" else line for line in text.split("\n"))
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(cleaned)
    return cleaned


if __name__ == "__main__":
    out = build_html()
    out = write_clean(OUT_PATH, out)
    print(f"wrote {OUT_PATH} ({len(out)} bytes)")
    print(f"issues: {len(ALL_ISSUES)}, existing: {len(EXISTING)}")
