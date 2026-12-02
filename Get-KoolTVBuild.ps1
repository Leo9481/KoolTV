#Requires -Version 5.1
# Download the latest successful main build, or select a run with -RunId.
# -Wait waits for the build job. -Destination overrides the FlareStore folder.
param(
    [ValidatePattern('^[0-9]+$')][string]$RunId,
    [switch]$Wait,
    [string]$Destination = 'D:\Video\cFosSpeed\default_skin\system\transfer'
)

$ErrorActionPreference = 'Stop'
$repo = 'Leo9481/KoolTV'
function Invoke-GitHub([string[]]$Arguments) {
    $result = & gh @Arguments
    if ($LASTEXITCODE -ne 0) { throw "GitHub CLI failed (exit $LASTEXITCODE)." }
    $result
}

if (!$RunId) {
    $query = @('run', 'list', '-R', $repo, '--workflow', 'build.yml', '--branch', 'main',
               '--limit', '1', '--json', 'databaseId')
    if (!$Wait) { $query += @('--status', 'success') }
    $runs = Invoke-GitHub $query | ConvertFrom-Json
    if (!$runs) { throw "No matching KoolTV build found." }
    $RunId = @($runs)[0].databaseId
}

do {
    $run = Invoke-GitHub @('run','view',$RunId,'-R',$repo,'--json','headSha,jobs,status,workflowName') | ConvertFrom-Json
    if ($run.workflowName -ne 'Build tvOS') { throw "Run $RunId is not a KoolTV build." }
    $job = $run.jobs | Where-Object name -eq 'build' | Select-Object -First 1
    if ($job.status -eq 'completed') {
        if ($job.conclusion -ne 'success') { throw "Run $RunId build job ended with $($job.conclusion)." }
        break
    }
    if ($run.status -eq 'completed') { throw "Run $RunId finished without a successful build job." }
    if (!$Wait) { throw "Run $RunId is still building. Use -Wait to wait for the IPA." }
    Write-Host "Waiting for KoolTV build $RunId..."
    Start-Sleep -Seconds 30
} while ($true)

if ($run.headSha -notmatch '^[0-9a-f]{40}$') { throw "Missing commit ID for run $RunId." }
$name = 'KoolTV-unsigned-' + $run.headSha.Substring(0, 7) + '.ipa'
$temp = Join-Path ([IO.Path]::GetTempPath()) ('kooltv-' + [guid]::NewGuid())
[IO.Directory]::CreateDirectory($temp) | Out-Null
try {
    # gh extracts the outer artifact ZIP. Keep the IPA intact for FlareStore.
    Invoke-GitHub @('run','download',$RunId,'-R',$repo,'--name','KoolTV-unsigned','--dir',$temp)
    $ipa = Join-Path $temp 'KoolTV.ipa'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($ipa)
    try {
        foreach ($entry in @('Payload/KoolTV.app/Info.plist','Payload/KoolTV.app/KoolTV')) {
            if ($archive.GetEntry($entry).Length -le 0) { throw "Invalid KoolTV IPA in run $RunId." }
        }
    } finally { $archive.Dispose() }

    $folder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
    [IO.Directory]::CreateDirectory($folder) | Out-Null
    $target = Join-Path $folder $name
    $stage = Join-Path $folder ('.kooltv-' + [guid]::NewGuid() + '.tmp')
    $lock = [IO.FileStream]::new((Join-Path $folder '.kooltv-download.lock'), 'OpenOrCreate',
                                 'ReadWrite', 'None', 4096, 'DeleteOnClose')
    try {
        [IO.File]::Copy($ipa, $stage)
        if ([IO.File]::Exists($target)) {
            [IO.File]::Replace($stage, $target, "$stage.previous")
        } else {
            [IO.File]::Move($stage, $target)
        }
        Get-ChildItem -LiteralPath $folder -File -Filter 'KoolTV-unsigned-*.ipa' |
            Where-Object { $_.Name -match '^KoolTV-unsigned-[0-9a-f]{7}\.ipa$' -and $_.Name -ne $name } |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName }
        Write-Host "Saved $target"
    } finally {
        try {
            [IO.File]::Delete($stage)
            [IO.File]::Delete("$stage.previous")
        } finally { $lock.Dispose() }
    }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}
