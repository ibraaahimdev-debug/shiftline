@echo off
rem Double-click on the factory PC to share the server with your laptop through Tailscale.
rem Windows asks for administrator rights; the window stays open at the end.
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0setup_tailscale.ps1\"')"
