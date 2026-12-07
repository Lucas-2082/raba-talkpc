@echo off
chcp 65001 >nul
rem Claude Code를 PC Voice 채널과 함께 켭니다.
rem 1) 아래 cd 줄을 내 프로젝트 폴더(.mcp.json 이 있는 곳)로 바꾸세요.
cd /d C:\my-project
claude --dangerously-load-development-channels server:pc_voice
pause
