# kstudio-config — 出厂 `config.kcl` 模板（P16）

复制到任意项目的 `.kstudio/`：

```bash
cp config.kcl.example /path/to/repo/.kstudio/config.kcl
# 可选本机覆盖（私人 host/workdir/密钥；勿入库）
# cp config.kcl.example /path/to/repo/.kstudio/config.local.kcl  # 再删成只留覆盖段
```

## 每台机必填什么

| 字段 | 作用 |
| --- | --- |
| `class` / `label` | 能力类 + 派工「机器：」 |
| `connect.via` / `command` / `workdir` | **怎么连上**；`command` 会进派工「连接：」 |
| `use.summary` / `open_session` / `typical` / `dont` | **连上后怎么用**；`open_session` 进「用法：」 |
| `prefs.role.*.prefer_machine` | 席位偏好（提示，不静默绑定） |

查看已解析卡片：

```bash
python3 .kstudio/workflow/load-config.py --machine win-dev
python3 .kstudio/workflow/load-config.py --role R
```

规范：`docs/project-config-kcl.md` · 机器提示：`docs/environment-prompt.md`（P12）
