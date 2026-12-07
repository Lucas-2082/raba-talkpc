@echo off
chcp 65001 >nul
rem Gemini CLI를 PC 일꾼으로 쓰는 경우 (Claude Code 없이).
rem 1) PCVOICE_TOKEN 을 나만의 암호(12자 이상)로 바꾸세요.
rem 2) cd 줄을 Gemini CLI가 일할 폴더로 바꾸세요.
set PCVOICE_TOKEN=여기에-12자-이상-나만의-암호
cd /d C:\my-project
python "%~dp0pc_voice_bridge.py" --mode command --cmd "gemini -y -p"
pause
