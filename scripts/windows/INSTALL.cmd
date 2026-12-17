@echo off
rem Double-click to install or update the MS Laboratories server.
rem Windows asks for administrator rights; the window stays open at the end.
powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0install_server.ps1\"')"
