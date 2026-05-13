@echo off
setlocal
cd /d "%~dp0foodresq-connect-feed-main\backend"
if not exist "pom.xml" (
  echo ERROR: pom.xml not found. Expected: %%~dp0foodresq-connect-feed-main\backend\pom.xml
  exit /b 1
)
mvn %* spring-boot:run
