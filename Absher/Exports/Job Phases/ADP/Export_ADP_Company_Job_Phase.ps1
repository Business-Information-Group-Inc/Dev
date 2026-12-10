#requires -Version 5.1

<#
.SYNOPSIS
    Executes dbo.cspBIG_ADP_CoJobPhasesMakeFile and exports one CSV file per FileType to:
    C:\ADP\Output\Company_Job_Phase

.DESCRIPTION
    The script:
      1. Connects to SQL Server.
      2. Executes dbo.cspBIG_ADP_CoJobPhasesMakeFile.
      3. Reads each distinct FileType from dbo.ctADPPhasesFile.
      4. Writes the ordered Data rows to <FileType>.csv.
      5. Logs the run to C:\ADP\Output\Company_Job_Phase\Log.
      6. Deletes log files older than 30 days.

    Existing CSV files with the same name are overwritten.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

###############################################################################
# CONFIGURATION
###############################################################################

$SqlServer                = 'HQYH-SQL.viewpointdata.cloud,5779'
$Database                 = 'Viewpoint'
$StoredProcedure          = 'dbo.cspBIG_ADP_CoJobPhasesMakeFile'

# Set to $true to use the Windows account running this script.
$UseWindowsAuthentication = $false

# Only used when $UseWindowsAuthentication = $false.
$SqlUser                  = 'BIGintegrationPROD'
$SqlPassword              = 'WinterWeather1786!'

$EncryptSqlConnection     = $true
$TrustServerCertificate   = $true
$ConnectionTimeoutSeconds = 30
$CommandTimeoutSeconds    = 0

$OutputFolder             = 'C:\ADP\Output\Company_Job_Phase'
$LogFolder                = 'C:\ADP\Output\Company_Job_Phase\Log'
$LogRetentionDays         = 30

# Existing files with the same name will be replaced.
$OverwriteExistingFiles   = $true

# Failure email settings.
$SendFailureEmail         = $true
$SmtpServer               = 'smtp.office365.com'
$SmtpPort                 = 587
$SmtpUser                 = 'ENTER_SMTP_USERNAME'
$SmtpPassword             = 'ENTER_SMTP_PASSWORD'
$MailFrom                 = 'ENTER_FROM_EMAIL'
$MailTo                   = 'ENTER_RECIPIENT_EMAIL'

###############################################################################
# FUNCTIONS
###############################################################################

$script:LogFile = $null

function Write-Log
{
    param
    (
          [Parameter(Mandatory = $true)]
          [string]$Message
        , [ValidateSet('INFO', 'WARN', 'ERROR')]
          [string]$Level = 'INFO'
    )

    $Line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Write-Host $Line

    if (-not [string]::IsNullOrWhiteSpace([string]$script:LogFile))
    {
        Add-Content -LiteralPath $script:LogFile -Value $Line -Encoding UTF8
    }
}

function Send-FailureEmail
{
    param
    (
          [Parameter(Mandatory = $true)]
          [string]$Subject
        , [Parameter(Mandatory = $true)]
          [string]$Body
        , [string]$Attachment
    )

    if (-not $SendFailureEmail)
    {
        return
    }

    $SecurePassword = ConvertTo-SecureString `
        $SmtpPassword `
        -AsPlainText `
        -Force

    $Credential = New-Object `
        System.Management.Automation.PSCredential `
        ($SmtpUser, $SecurePassword)

    $MailParameters = @{
          From       = $MailFrom
        ; To         = $MailTo
        ; Subject    = $Subject
        ; Body       = $Body
        ; SmtpServer = $SmtpServer
        ; Port       = $SmtpPort
        ; UseSsl     = $true
        ; Credential = $Credential
    }

    if (
        -not [string]::IsNullOrWhiteSpace([string]$Attachment) `
        -and (Test-Path -LiteralPath $Attachment)
    )
    {
        $MailParameters['Attachments'] = $Attachment
    }

    Send-MailMessage @MailParameters
}

function Assert-Configuration
{
    foreach ($Value in @($SqlServer, $Database, $StoredProcedure, $OutputFolder, $LogFolder))
    {
        if ([string]::IsNullOrWhiteSpace([string]$Value))
        {
            throw 'One or more required configuration values are blank.'
        }
    }

    if (-not $UseWindowsAuthentication)
    {
        if ([string]::IsNullOrWhiteSpace($SqlUser) -or [string]::IsNullOrWhiteSpace($SqlPassword))
        {
            throw 'SqlUser and SqlPassword are required when UseWindowsAuthentication is false.'
        }
    }

    if ($LogRetentionDays -lt 0)
    {
        throw 'LogRetentionDays cannot be less than zero.'
    }
}

function Remove-ExpiredLogs
{
    param
    (
          [Parameter(Mandatory = $true)]
          [string]$Folder
        , [Parameter(Mandatory = $true)]
          [int]$RetentionDays
    )

    if (-not (Test-Path -LiteralPath $Folder))
    {
        return
    }

    $CutoffDate = (Get-Date).AddDays(-$RetentionDays)

    Get-ChildItem -LiteralPath $Folder -File -Filter '*.log' |
        Where-Object { $_.LastWriteTime -lt $CutoffDate } |
        Remove-Item -Force
}

function Get-SafeFileName
{
    param
    (
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $SafeName = $Name.Trim()

    foreach ($Character in [System.IO.Path]::GetInvalidFileNameChars())
    {
        $SafeName = $SafeName.Replace([string]$Character, '_')
    }

    if ([string]::IsNullOrWhiteSpace($SafeName))
    {
        throw "FileType '$Name' did not produce a valid filename."
    }

    return $SafeName
}

function New-SqlConnection
{
    $Builder = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $Builder['Data Source']            = $SqlServer
    $Builder['Initial Catalog']        = $Database
    $Builder['Encrypt']                = $EncryptSqlConnection
    $Builder['TrustServerCertificate'] = $TrustServerCertificate
    $Builder['Connect Timeout']        = $ConnectionTimeoutSeconds
    $Builder['Application Name']       = 'ADP Company Job Phase Export'

    if ($UseWindowsAuthentication)
    {
        $Builder['Integrated Security'] = $true
    }
    else
    {
        $Builder['User ID']  = $SqlUser
        $Builder['Password'] = $SqlPassword
    }

    $Connection = New-Object System.Data.SqlClient.SqlConnection($Builder.ConnectionString)
    $Connection.Open()

    return $Connection
}

function Invoke-ExportProcedure
{
    param
    (
        [Parameter(Mandatory = $true)]
        [System.Data.SqlClient.SqlConnection]$Connection
    )

    $Command = $Connection.CreateCommand()
    $Command.CommandText = "SET NOCOUNT ON; EXEC $StoredProcedure;"
    $Command.CommandTimeout = $CommandTimeoutSeconds

    try
    {
        [void]$Command.ExecuteNonQuery()
    }
    finally
    {
        $Command.Dispose()
    }
}

function Get-FileTypes
{
    param
    (
        [Parameter(Mandatory = $true)]
        [System.Data.SqlClient.SqlConnection]$Connection
    )

    $Command = $Connection.CreateCommand()
    $Command.CommandText = @'
SET NOCOUNT ON;

SELECT DISTINCT
      FileType
FROM dbo.ctADPPhasesFile
WHERE ISNULL(FileType, '') <> ''
ORDER BY FileType;
'@
    $Command.CommandTimeout = $CommandTimeoutSeconds

    $Reader = $Command.ExecuteReader()
    $FileTypes = New-Object System.Collections.Generic.List[string]

    try
    {
        while ($Reader.Read())
        {
            $FileType = ([string]$Reader['FileType']).Trim()

            if (-not [string]::IsNullOrWhiteSpace($FileType))
            {
                [void]$FileTypes.Add($FileType)
            }
        }
    }
    finally
    {
        $Reader.Close()
        $Reader.Dispose()
        $Command.Dispose()
    }

    return $FileTypes
}

function Export-FileType
{
    param
    (
          [Parameter(Mandatory = $true)]
          [System.Data.SqlClient.SqlConnection]$Connection
        , [Parameter(Mandatory = $true)]
          [string]$FileType
        , [Parameter(Mandatory = $true)]
          [string]$OutputPath
    )

    if ((Test-Path -LiteralPath $OutputPath) -and -not $OverwriteExistingFiles)
    {
        throw "The output file already exists: $OutputPath"
    }

    $Command = $Connection.CreateCommand()
    $Command.CommandText = @'
SET NOCOUNT ON;

SELECT
      [Data]
FROM dbo.ctADPPhasesFile
WHERE FileType = @FileType
ORDER BY SortOrder, RecOrder;
'@
    $Command.CommandTimeout = $CommandTimeoutSeconds

    $Parameter = $Command.Parameters.Add('@FileType', [System.Data.SqlDbType]::VarChar, 255)
    $Parameter.Value = $FileType

    # UTF-8 without a byte-order mark.
    $Encoding = New-Object System.Text.UTF8Encoding($false)
    $Writer = New-Object System.IO.StreamWriter($OutputPath, $false, $Encoding)
    $Reader = $null
    $RowCount = 0

    try
    {
        $Reader = $Command.ExecuteReader()

        while ($Reader.Read())
        {
            $Line = if ($Reader.IsDBNull(0)) { '' } else { [string]$Reader.GetValue(0) }

            # Matches sqlcmd -W behavior by removing trailing whitespace only.
            $Writer.WriteLine($Line.TrimEnd())
            $RowCount++
        }
    }
    finally
    {
        if ($null -ne $Reader)
        {
            $Reader.Close()
            $Reader.Dispose()
        }

        $Writer.Flush()
        $Writer.Dispose()
        $Command.Dispose()
    }

    return $RowCount
}

###############################################################################
# MAIN
###############################################################################

$Connection = $null
$ExitCode = 0

try
{
    Assert-Configuration

    foreach ($Folder in @($OutputFolder, $LogFolder))
    {
        if (-not (Test-Path -LiteralPath $Folder))
        {
            [void](New-Item -ItemType Directory -Path $Folder -Force)
        }
    }

    Remove-ExpiredLogs -Folder $LogFolder -RetentionDays $LogRetentionDays

    $script:LogFile = Join-Path $LogFolder ("Company_Job_Phase_Export_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

    Write-Log 'Starting Company Job Phase export.'
    Write-Log "Output folder: $OutputFolder"
    Write-Log "Log folder: $LogFolder"
    Write-Log "Log retention: $LogRetentionDays day(s)."

    $Connection = New-SqlConnection
    Write-Log "Connected to $SqlServer / $Database."

    Write-Log "Executing $StoredProcedure."
    Invoke-ExportProcedure -Connection $Connection

    $FileTypes = Get-FileTypes -Connection $Connection

    if (@($FileTypes).Count -eq 0)
    {
        throw 'No FileType rows were returned from dbo.ctADPPhasesFile.'
    }

    $FileCount = 0
    $TotalRows = 0

    foreach ($FileType in $FileTypes)
    {
        $SafeName = Get-SafeFileName -Name $FileType
        $FilePath = Join-Path $OutputFolder ($SafeName + '.csv')

        Write-Log "Exporting FileType '$FileType' to '$FilePath'."
        $RowCount = Export-FileType -Connection $Connection -FileType $FileType -OutputPath $FilePath

        Write-Log "Created '$FilePath' with $RowCount row(s)."
        $FileCount++
        $TotalRows += $RowCount
    }

    Write-Log "Export completed successfully. Files: $FileCount. Rows: $TotalRows."
}
catch
{
    $ExitCode = 1
    $ErrorText = $_.Exception.ToString()

    Write-Log `
        -Message $ErrorText `
        -Level 'ERROR'

    try
    {
        Send-FailureEmail `
            -Subject 'ADP Company Job Phase Export FAILED' `
            -Body @"
The ADP Company Job Phase export failed.

Computer:
$env:COMPUTERNAME

SQL Server:
$SqlServer

Database:
$Database

Time:
$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

Error:

$ErrorText

The execution log is attached when available.
"@ `
            -Attachment $script:LogFile

        Write-Log 'Failure notification email sent.'
    }
    catch
    {
        Write-Log `
            -Message ("The failure notification email could not be sent. {0}" -f $_.Exception.ToString()) `
            -Level 'ERROR'
    }
}
finally
{
    if ($null -ne $Connection)
    {
        if ($Connection.State -ne [System.Data.ConnectionState]::Closed)
        {
            $Connection.Close()
        }

        $Connection.Dispose()
    }
}

exit $ExitCode
