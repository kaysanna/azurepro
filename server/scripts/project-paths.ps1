function Get-AzureGitRoot([string]$Root) {
    $Root=[IO.Path]::GetFullPath($Root)
    if(Test-Path -LiteralPath (Join-Path $Root '.git')){return $Root}
    if((Split-Path $Root -Leaf) -eq 'server'){
        $parent=Split-Path $Root -Parent
        if(Test-Path -LiteralPath (Join-Path $parent '.git')){return $parent}
    }
    return $null
}
