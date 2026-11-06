# 构建本机代理，然后启动 KStudio。
# 额外参数会传给 KStudio，例如：just dev --demo
dev *args:
    cargo build --package kstudio-agent
    cargo run --package kstudio -- {{args}}
