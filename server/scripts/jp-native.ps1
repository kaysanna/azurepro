function Assert-JpNativeClient([string]$Client){
    $assembly=Join-Path $Client 'GameAssembly.dll'
    if(-not(Test-Path -LiteralPath $assembly -PathType Leaf)){throw 'GameAssembly.dll was not found in that folder'}
    if((Get-FileHash -LiteralPath $assembly -Algorithm SHA256).Hash -ne '8D300E0258F1140A1197F939463BA47DB4E4A1D2CE7290179814AA2E4D8DBEF8'){
        throw 'Unsupported GameAssembly.dll. This branch needs the 1.1 beta client (game 1.0.100.26).'
    }
    $unity=Join-Path $Client 'UnityPlayer.dll'
    if(-not(Test-Path -LiteralPath $unity -PathType Leaf) -or
       (Get-FileHash -LiteralPath $unity -Algorithm SHA256).Hash -notin @('343D7D3203B4B425DFA6F864B417D323BA554051214A42F98FB06F481D08E2A2')){
        throw 'Unsupported UnityPlayer.dll. This branch needs the 1.1 beta client.'
    }
    if(Test-Path -LiteralPath (Join-Path $Client '.cache/azurepro-legacy.json')){
        throw 'This JP client has a legacy table overlay. Use a clean official client folder.'
    }
}

$script:JpCoreFiles=[ordered]@{
    'qokea7r2gyo01bqmciwaqa.r'='236E0FBBD66E05C51AD73365CA37C79440F8079E5E84BBAED1AF8BA282F0957B'
    'cx5nc50zzerbcr6kjie37w.r'='E4E99E9E271DBAD75545B09429A05C9F5559DCE62D50AC992CA5BF1A2B04F21B'
    'kpuurqm2yrb2j2getrxtq.r'='9F9F79BA3284200D35B3BF7CA78763B83690FCCE8EF542F09FD0E664F4AF202B'
    'oggdx4zt31l1xdz1jpe3ba.r'='188AA71FBD7E4188D3E3C1895AB1D2D5F11F586AD268FF8B9D0E419F98583BC6'
    'pzoyt82swdqbjjmm8i4pa.r'='7411457DA7076794BC9890BAED3029B43720967FD4753CF0573F3361882F458F'
}
function Test-JpCoreFile([string]$Folder,[string]$Name){
    $path=Join-Path $Folder $Name
    return (Test-Path -LiteralPath $path -PathType Leaf) -and (Get-Sha256 $path) -eq $script:JpCoreFiles[$Name]
}
function Get-JpNativeCoreFolder([string]$Client,[string]$Name){
    $package=if($Name -eq 'qokea7r2gyo01bqmciwaqa.r'){'raw_streaming_package'}else{'raw_base_package'}
    return Join-Path $Client "AzurPromilia_Data/.res/$package/BundleFiles"
}
function Test-JpNativeCore([string]$Client){
    foreach($name in $script:JpCoreFiles.Keys){if(-not(Test-JpCoreFile (Get-JpNativeCoreFolder $Client $name) $name)){return $false}}
    return $true
}

function Assert-JpTextResource([string]$Client){
    $target=Join-Path $Client 'AzurPromilia_Data/StreamingAssets/.res/raw_base_package/e93wzdggxfccjdshabeiw.r'
    if(-not(Test-Path -LiteralPath $target -PathType Leaf) -or (Get-Item -LiteralPath $target).Length -ne 146984251 -or
       (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne '9664EE561F8F1D24AC6E7C1CBC82DFE2ADB755E23C37C93A306A45C74BE7F892'){
        throw 'The 1.1 client''s text resource e93wzdggxfccjdshabeiw.r is missing or changed. Repair the game folder.'
    }
}
function Install-JpNativeCore([string]$Client,[string]$Root){
    $source=Join-Path $Root 'assets/jp/core'
    foreach($name in $script:JpCoreFiles.Keys){
        $folder=Get-JpNativeCoreFolder $Client $name
        if(Test-JpCoreFile $folder $name){continue}
        $target=Join-Path $folder $name
        if(Test-Path -LiteralPath $target){throw "The game's resource $name has an unexpected hash. No file was overwritten."}
        if(-not(Test-JpCoreFile $source $name)){throw "The bundled resource $name is missing or corrupt."}
        $null=New-Item -ItemType Directory -Path $folder -Force
        $temporary="$target.azurepro-tmp"
        if(Test-Path -LiteralPath $temporary){throw 'An earlier core installation is incomplete. Inspect the temporary file before retrying.'}
        try{
            Copy-Item -LiteralPath (Join-Path $source $name) -Destination $temporary
            if((Get-Sha256 $temporary) -ne $script:JpCoreFiles[$name]){throw 'Copied core resource failed verification.'}
            Move-Item -LiteralPath $temporary -Destination $target
        }catch{
            if(Test-Path -LiteralPath $temporary){Remove-Item -LiteralPath $temporary}
            throw
        }
        Write-Host "Installed and verified the game resource $name."
    }
}
