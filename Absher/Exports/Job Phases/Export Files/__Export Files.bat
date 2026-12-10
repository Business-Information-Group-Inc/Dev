@echo off
setlocal DisableDelayedExpansion

set "SERVER=HQYH-SQL.viewpointdata.cloud,5779"
set "DATABASE=Viewpoint"
set "LOGIN=BIGintegrationPROD"
set "PASSWORD=WinterWeather1786!"
set "OUTPUT=C:\Users\jfisher\OneDrive - Business Information Group Inc\__Dev\_Projects\Absher\Exports\Job Phases\Export Files"
set "PROC=dbo.cspADP_MakeFile"

if not exist "%OUTPUT%" mkdir "%OUTPUT%"

echo Running proc...
sqlcmd -S "%SERVER%" -d "%DATABASE%" -U "%LOGIN%" -P "%PASSWORD%" -N -C ^
    -Q "SET NOCOUNT ON; EXEC %PROC%;"

echo Exporting files...

for /f "usebackq tokens=* delims=" %%F in (`sqlcmd -S "%SERVER%" -d "%DATABASE%" -U "%LOGIN%" -P "%PASSWORD%" -N -C -h -1 -W -Q "SET NOCOUNT ON; SELECT DISTINCT FileType FROM dbo.ctADPPhasesFile WHERE ISNULL(FileType,'') <> '' ORDER BY FileType;"`) do (

    echo Exporting %%F to "%OUTPUT%\%%F.csv"

    sqlcmd -S "%SERVER%" -d "%DATABASE%" -U "%LOGIN%" -P "%PASSWORD%" -N -C ^
        -h -1 -W -s "," ^
        -Q "SET NOCOUNT ON; SELECT [Data] FROM dbo.ctADPPhasesFile WHERE FileType = '%%F' ORDER BY SortOrder, RecOrder;" ^
        -o "%OUTPUT%\%%F.csv"
)

echo Export complete.
pause