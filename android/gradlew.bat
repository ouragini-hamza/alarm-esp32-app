@echo off
where gradle >nul 2>nul
if errorlevel 1 (
  echo Gradle 9.3.1 is required. Install Gradle or use the GitHub Actions workflow.
  exit /b 1
)
gradle %*
