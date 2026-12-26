. (Join-Path $PSScriptRoot 'project-paths.ps1')
function Start-AzureDiagnostics([string]$Root,[string]$Kind) {
    $base=Join-Path $Root 'logs/sessions'
    $id=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')+'-'+$Kind+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
    $folder=Join-Path $base $id
    $null=New-Item -ItemType Directory -Path $folder -Force
    $commit=$null;$dirty=$null
    try{
        $git=Get-Command git.exe -ErrorAction SilentlyContinue|Select-Object -First 1
        $gitRoot=Get-AzureGitRoot $Root
        if($git -and $gitRoot){
            $commit=(& $git.Source -c "safe.directory=$gitRoot" -C $Root rev-parse HEAD 2>$null|Out-String).Trim()
            $dirty=[bool]((& $git.Source -c "safe.directory=$gitRoot" -C $Root status --porcelain --untracked-files=no 2>$null|Out-String).Trim())
        }
    }catch{}
    $build=@{}
    $receipt=Join-Path $Root '.local/build.json'
    if(Test-Path -LiteralPath $receipt){
        try{$b=Get-Content -LiteralPath $receipt -Raw|ConvertFrom-Json
            foreach($key in @('source_sha256','server_sha256','launcher_sha256','cdn_sha256')){$build[$key]=$b.$key}
        }catch{}
    }
    $metadata=[ordered]@{schema=1;session=$id;command=$Kind;started_utc=[DateTime]::UtcNow.ToString('o');finished_utc=$null;status='running';git_commit=$commit;tracked_changes=$dirty;client_revision=35166676;game_version='1.0.100.26';windows_version=[Environment]::OSVersion.VersionString;process_64bit=[Environment]::Is64BitProcess;powershell=$PSVersionTable.PSVersion.ToString();build=$build}
    $state=[pscustomobject]@{Folder=$folder;Metadata=$metadata;Transcript=$false}
    $metadata|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $folder 'session.json') -Encoding utf8
    try{$null=Start-Transcript -LiteralPath (Join-Path $folder 'command.log') -Force -ErrorAction Stop;$state.Transcript=$true}catch{}
    Write-Host "Diagnostics: $folder"
    return $state
}
function Stop-AzureDiagnostics($State,[string]$Failure) {
    if(-not $State){return}
    $State.Metadata.finished_utc=[DateTime]::UtcNow.ToString('o')
    $State.Metadata.status=if($Failure){'failed'}else{'completed'}
    if($Failure){$Failure|Set-Content -LiteralPath (Join-Path $State.Folder 'failure.log') -Encoding utf8}
    $State.Metadata|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $State.Folder 'session.json') -Encoding utf8
    if($State.Transcript){try{$null=Stop-Transcript -ErrorAction Stop}catch{}}
}
