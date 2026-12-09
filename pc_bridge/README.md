# Claude Code Remote Approvals (PC Bridge)

Ushbu skript kompyuteringizdagi Claude Code ruxsat (`Allow / Deny`) so'raganda uni telefoningizdagi **Claude Limitlar** ilovasining **Approvals** bo'limiga yuboradi.

## Ishga tushirish (1 marta)
PowerShell'da quyidagini ishga tushiring:
```powershell
cd C:\Users\hp\.gemini\antigravity\scratch\claude_limit_tracker\pc_bridge
.\start_bridge.ps1
```

Skript:
1. `~/.claude/settings.json` ga `PermissionRequest` hook'ini avtomatik ulaydi.
2. Bridge serverni `8765`-portda ishga tushiradi va ekranda **URL** hamda **Auth Token** ni chiqaradi.
3. Telefoningizdagi ilovada **Approvals** bo'limini ochib, shu **URL** (ko'chadan ulanish uchun kompyuteringizning **Tailscale IP** si, masalan `http://100.x.y.z:8765`) va **Auth Token** ni kiritib **Save & Connect** ni bosing.

*Eslatma: `approval_server.py` o'chiq paytda Claude Code kompyuter terminalida odatdagidek o'zi ruxsat so'rayveradi.*
