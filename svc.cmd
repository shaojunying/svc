@echo off
pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0svc.ps1" %*
