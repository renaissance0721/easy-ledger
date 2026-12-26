# Easy Ledger 自托管 VPS 同步服务（可选）

Easy Ledger 默认纯离线单机可用；仅在你需要 Windows + Android 多端双向同步或云端自动定时入账时，才需要部署本服务。

## 快速启动（Docker Compose）

```bash
cd deploy
export EASY_LEDGER_SYNC_SECRET="替换为你自己的高强度同步口令"
docker compose up -d --build
```

验证健康检查：
```bash
curl http://127.0.0.1:8787/health
```

> 生产公网使用请务必通过 Caddy / Nginx 挂载 HTTPS 证书，不要裸奔明文 HTTP。

## 本地直接运行（开发/局域网自用）

```powershell
Set-Location server
dart pub get
$env:EASY_LEDGER_SYNC_SECRET = "my-local-sync-secret"
$env:EASY_LEDGER_PORT = "8787"
dart run bin/server.dart
```

## 接口总览

| 路径 | 作用 |
|---|---|
| `GET /health` | 健康检查与同步基线版本 |
| `POST /api/v1/devices/bind` | 使用主口令绑定设备并颁发独立设备 Bearer Token |
| `GET /api/v1/devices` / `POST /api/v1/devices/revoke` | 查看在线设备列表与吊销设备凭据 |
| `GET /api/v1/sync/summary` | 获取云端账本实体计数与钱包余额摘要（首次绑定预览用） |
| `POST /api/v1/sync/bootstrap` | 首次绑定初始化（`merge` / `upload_local` / `use_remote`） |
| `POST /api/v1/sync/push` | 幂等推送本机 `sync_outbox`，返回已接受条目与冲突详情 |
| `GET /api/v1/sync/pull` | 按 `sinceSeq` 增量拉取他端变更或重建基线快照 |
| `POST /api/v1/sync/scheduler` / `GET /api/v1/sync/scheduler/runs` | 开关/触发 VPS 云端周期任务调度与查看执行日志 |
