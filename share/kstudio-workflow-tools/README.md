# kstudio-workflow-tools — 出厂 AI 工程脚本（P15 / P16）

复制到任意项目的 `.kstudio/workflow/`：

```bash
cp sitrep.py progress-scan.py wiki-site.py load-config.py sync-k-skills.py verify-ai-eng.py print-paste.sh tty-fmt.py clean-kstudio.py \
  /path/to/repo/.kstudio/workflow/
cp -R wiki-assets /path/to/repo/.kstudio/workflow/
chmod +x print-paste.sh tty-fmt.py
```

`/k-progress` → `progress-scan.py`（只吐 GOALS/refs，不发明%）。  
`/k-wiki` → `wiki-site.py`（DeepWiki 风格静态站 → `wiki/site/index.html`）。  
`/k-clean` → `clean-kstudio.py`（默认 dry-run；加 `--apply` 才删除）。  
短报样例 → `tty-fmt.py report <席> --machine … --result … --cost …`（无值参数省略；首行聚合席位·机器·结果·代价）。

`wiki-assets/` 须完整复制。生成器复用原 KRun `styles.css` 与资源，保留白色三栏、
基础字体、颜色与间距；使用原组件优化菜单分组、标签和内容层级。若包含少量 wiki
补充样式，复用项目 `runtime/docs/assets/` 的基础样式时也须复制。

修改生成器后，在 KStudio 仓根运行 `python3 scripts/test_wiki_site.py`，再运行
`python3 .kstudio/workflow/wiki-site.py`。检查输出的 `file://` 地址，核验桌面与窄屏的
菜单分组、当前页、H2/H3 目录、锚点、键盘操作和相对链接，并对照原 KRun 截图检查
视觉风格保留。正文不自动重复首段，代码示例保持原意，来源与构建信息置于页脚。

技术结论应链接到实际项目文件与产物，路径相对原 Markdown 解析；源码可用
`#Lx` / `#Lx-Ly` 定位本地阅读页。仅将被引用的项目原件及其必要本地 HTML/CSS/
图片/脚本资源随站点保存，使报告、图片、PDF 和源码原件在站内以 `file://` 打开；
保留真实仓库相对路径标识。缺失或越界引用不得伪造，不跟随仓外符号链接、不复制整仓。
每页仅列实际引用，核对文件与行号，不把历史报告或证据索引当作本次验收。
浏览器核验包含真实 PNG 和带本地样式的 HTML 产物；无需服务器或远程集成。

配套：

- skills → `share/kstudio-skills/`
- config → `share/kstudio-config/config.kcl.example`

规范：`docs/conductor-skills.md` · `docs/project-config-kcl.md` · `docs/ai-engineering-conformance.md`
