param(
    [Parameter(Mandatory)][string]$QueryFile,
    [Parameter(Mandatory)][string]$ResultFile
)

$ErrorActionPreference = 'Stop'
$target = 'DNBY-sql.viewpointdata.cloud,6293'
Import-Module CredentialManager -ErrorAction Stop
$credential = Get-StoredCredential -Target $target -ErrorAction Stop
if ($credential -isnot [System.Management.Automation.PSCredential]) {
    throw 'Saved DNBY credential is unavailable in this Windows session.'
}

$builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
$builder['Data Source'] = 'tcp:' + $target
$builder['Initial Catalog'] = 'Viewpoint'
$builder['User ID'] = $credential.UserName
$builder['Password'] = $credential.GetNetworkCredential().Password
$builder['Encrypt'] = $true
$builder['TrustServerCertificate'] = $true
$builder['Connect Timeout'] = 12
$builder['Application Name'] = 'DNBY Field Ticket verification'
$connection = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
$command = $connection.CreateCommand()
$command.CommandTimeout = 45
$command.CommandText = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $QueryFile).Path)
$results = [Collections.Generic.List[object]]::new()
$failure = $null
try {
    $connection.Open()
    $reader = $command.ExecuteReader()
    try {
        do {
            if ($reader.FieldCount -eq 0) { continue }
            $names = @(for ($i = 0; $i -lt $reader.FieldCount; $i++) { $reader.GetName($i) })
            $rows = [Collections.Generic.List[object]]::new()
            while ($reader.Read()) {
                $row = [ordered]@{}
                for ($i = 0; $i -lt $reader.FieldCount; $i++) {
                    $value = $reader.GetValue($i)
                    if ($value -is [DBNull]) { $value = $null }
                    if ($value -is [DateTime]) { $value = $value.ToString('yyyy-MM-ddTHH:mm:ss.fffffff') }
                    if ($value -is [byte[]]) { $value = [BitConverter]::ToString($value) }
                    $row[$names[$i]] = $value
                }
                $rows.Add([pscustomobject]$row)
            }
            $label = if ($rows.Count -and $names[0] -eq 'ResultSet') { $rows[0].ResultSet } else { $names[0] }
            $results.Add([pscustomobject]@{ label = $label; columns = $names; rows = $rows.ToArray() })
            "$($results.Count). $label ($($rows.Count) rows)"
        } while ($reader.NextResult())
    } finally {
        $reader.Dispose()
    }
} catch [System.Data.SqlClient.SqlException] {
    $failure = $_.Exception
} finally {
    $command.Dispose()
    $connection.Dispose()
    $builder.Clear()
}
$full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultFile)
[IO.File]::WriteAllText($full, (ConvertTo-Json -InputObject $results.ToArray() -Depth 8), [Text.UTF8Encoding]::new($false))
if ($failure) {
    foreach ($item in $failure.Errors) {
        if ($item.Number -eq 18456) { 'SQL login failed (18456).' }
        else { "SQL $($item.Number) at line $($item.LineNumber) $($item.Message)" }
    }
    exit 1
}
