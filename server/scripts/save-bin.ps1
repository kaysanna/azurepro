if (-not ('AzureSaveBin' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Collections.Generic;
using System.Security.Cryptography;
public class AzureSaveImage {
 public string Account;
 public SortedDictionary<string,byte[]> Records = new SortedDictionary<string,byte[]>(StringComparer.Ordinal);
 public byte[] Bytes;
}
public static class AzureSaveBin {
 const int Limit=64*1024*1024;
 static readonly Encoding Utf8=new UTF8Encoding(false,true);
 static readonly Regex Account=new Regex(@"\A[A-Za-z0-9_-]{1,127}\z");
 static bool ValidPath(string p) {
  if(p.Length==0||Utf8.GetByteCount(p)>1024||p.StartsWith("/")||p.EndsWith("/")||p.IndexOf('\\')>=0||p.IndexOf(':')>=0||p.IndexOf('\0')>=0)return false;
  foreach(var part in p.Split('/')) {
   if(part=="."||part==".."||part.EndsWith(".")||!Regex.IsMatch(part,@"\A[A-Za-z0-9_.-]+\z"))return false;
   var stem=part.Split('.')[0].ToUpperInvariant();
   if(Regex.IsMatch(stem,"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$"))return false;
  }
  if(p=="account/counter")return true;
  if(p.StartsWith("account/by-open-id/"))return Account.IsMatch(p.Substring(19));
  var match=Regex.Match(p,@"\Aplayer/by-id/([1-9][0-9]*)/.+\z");
  uint id;return match.Success&&uint.TryParse(match.Groups[1].Value,out id)&&id!=0;
 }
 static void Validate(AzureSaveImage s) {
  if(!Account.IsMatch(s.Account)||Regex.IsMatch(s.Account,"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$",RegexOptions.IgnoreCase)||s.Records.Count>4096)throw new InvalidDataException("Invalid preferred account or record count");
  var aliases=new HashSet<string>(StringComparer.Ordinal);
  foreach(var pair in s.Records) {
   if(!ValidPath(pair.Key))throw new InvalidDataException("Invalid canonical save record path");
   if(pair.Key.StartsWith("account/by-open-id/")) {
    var alias=pair.Key.Substring(19);aliases.Add(alias);
    var value=Utf8.GetString(pair.Value);
    var matches=Regex.Matches(value,"\\A[ \\t\\r\\n]*player_id[ \\t\\r\\n]*=[ \\t\\r\\n]*([0-9]+)[ \\t\\r\\n]*\\z");
    uint id;if(matches.Count!=1||!uint.TryParse(matches[0].Groups[1].Value,out id)||id==0)throw new InvalidDataException("Invalid account player reference");
    var prefix="player/by-id/"+id+"/";bool partial=false;
    foreach(var key in s.Records.Keys)if(key.StartsWith(prefix,StringComparison.Ordinal)){partial=true;break;}
    if(partial&&!s.Records.ContainsKey(prefix+"basicinfo"))throw new InvalidDataException("Partial player data is missing basicinfo");
   }
  }
  var players=new HashSet<string>(StringComparer.Ordinal);
  foreach(var key in s.Records.Keys)if(key.StartsWith("player/by-id/",StringComparison.Ordinal))players.Add(key.Split('/')[2]);
  foreach(var player in players)if(!s.Records.ContainsKey("player/by-id/"+player+"/basicinfo"))throw new InvalidDataException("Partial player data is missing basicinfo");
  byte[] counter;
  if(s.Records.TryGetValue("account/counter",out counter)) {
   string value=Utf8.GetString(counter).Trim(' ','\t','\r','\n');uint id;
   if(!Regex.IsMatch(value,"^[0-9]+$")||!uint.TryParse(value,out id)||id==0)throw new InvalidDataException("Invalid account counter");
  }
  if(aliases.Count!=0&&!aliases.Contains(s.Account))throw new InvalidDataException("Preferred account is not present in the save");
 }
 public static AzureSaveImage ReadFile(string path) {
  var n=new FileInfo(path).Length;if(n<64||n>Limit+64)throw new InvalidDataException("Invalid save file size");
  using(var stream=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)) {
   if(stream.Length<64||stream.Length>Limit+64)throw new InvalidDataException("Invalid save file size");
   byte[] bytes=new byte[(int)stream.Length];int offset=0;
   while(offset<bytes.Length){int got=stream.Read(bytes,offset,bytes.Length-offset);if(got==0)throw new InvalidDataException("Truncated save read");offset+=got;}
   return Read(bytes);
  }
 }
 public static AzureSaveImage Read(byte[] bytes) {
  if(bytes.Length<64||bytes.Length>Limit+64)throw new InvalidDataException("Invalid save file size");
  var image=new AzureSaveImage();image.Bytes=bytes;
  using(var stream=new MemoryStream(bytes,false))using(var reader=new BinaryReader(stream,Utf8)) {
   if(Encoding.ASCII.GetString(reader.ReadBytes(8))!="AZUPSAVE"||reader.ReadUInt32()!=1||reader.ReadUInt32()!=3075915)throw new InvalidDataException("Unsupported save version or JP resource revision");
   uint count=reader.ReadUInt32();int alen=reader.ReadUInt16();int reserved=reader.ReadUInt16();ulong plen=reader.ReadUInt64();
   byte[] expected=reader.ReadBytes(32);
   if(count>4096||alen<1||alen>127||reserved!=0||plen!=(ulong)(bytes.Length-64))throw new InvalidDataException("Invalid save header");
   using(var sha=SHA256.Create()) {
    sha.TransformBlock(bytes,0,32,null,0);sha.TransformFinalBlock(bytes,64,bytes.Length-64);
    for(int i=0;i<32;i++)if(expected[i]!=sha.Hash[i])throw new InvalidDataException("Save checksum mismatch");
   }
   byte[] a=reader.ReadBytes(alen);if(a.Length!=alen)throw new InvalidDataException("Truncated account");
   foreach(var b in a)if(b>127)throw new InvalidDataException("Account must be ASCII");image.Account=Encoding.ASCII.GetString(a);
   string previous=null;
   for(uint i=0;i<count;i++) {
    if(stream.Length-stream.Position<10)throw new InvalidDataException("Truncated record header");
    int length=reader.ReadUInt16();ulong size=reader.ReadUInt64();
    if(length<1||length>1024||size>(ulong)Limit||(ulong)(stream.Length-stream.Position)<(ulong)length+size)throw new InvalidDataException("Invalid record length");
    string path=Utf8.GetString(reader.ReadBytes(length));
    if(previous!=null&&StringComparer.Ordinal.Compare(previous,path)>=0)throw new InvalidDataException("Duplicate or unsorted record paths");
    previous=path;image.Records.Add(path,reader.ReadBytes((int)size));
   }
   if(stream.Position!=stream.Length)throw new InvalidDataException("Unexpected trailing save bytes");
  }
  Validate(image);return image;
 }
 public static byte[] Build(IDictionary<string,byte[]> records,string preferred) {
  var image=new AzureSaveImage();image.Account=preferred;
  foreach(var pair in records)image.Records.Add(pair.Key,pair.Value);Validate(image);
  using(var stream=new MemoryStream())using(var writer=new BinaryWriter(stream,Utf8)) {
   writer.Write(Encoding.ASCII.GetBytes("AZUPSAVE"));writer.Write((uint)1);writer.Write((uint)3075915);writer.Write((uint)records.Count);writer.Write((ushort)preferred.Length);writer.Write((ushort)0);writer.Write((ulong)0);writer.Write(new byte[32]);writer.Write(Encoding.ASCII.GetBytes(preferred));
   foreach(var pair in image.Records) {
    byte[] path=Utf8.GetBytes(pair.Key);writer.Write((ushort)path.Length);writer.Write((ulong)pair.Value.Length);writer.Write(path);writer.Write(pair.Value);
    if(stream.Length>Limit+64)throw new InvalidDataException("Save exceeds64MiB limit");
   }
   writer.Flush();stream.Position=24;writer.Write((ulong)(stream.Length-64));writer.Flush();byte[] bytes=stream.ToArray();
   using(var sha=SHA256.Create()) {sha.TransformBlock(bytes,0,32,null,0);sha.TransformFinalBlock(bytes,64,bytes.Length-64);Array.Copy(sha.Hash,0,bytes,32,32);}
   Read(bytes);return bytes;
  }
 }
}
"@
}
function Get-ActiveSavePath([string]$Root) { [IO.Path]::GetFullPath((Join-Path $Root 'saves/active.bin')) }
function Read-SaveBin([string]$Path) { [AzureSaveBin]::ReadFile([IO.Path]::GetFullPath($Path)) }
function New-SaveBinFromDirectory([string]$Directory,[string]$PreferredAccount) {
    $source=(Resolve-Path -LiteralPath $Directory).Path
    $records=New-Object 'Collections.Generic.Dictionary[string,byte[]]' ([StringComparer]::Ordinal)
    $pending=New-Object 'Collections.Generic.Stack[string]';$pending.Push($source)
    [long]$total=127;[int]$folders=0
    while($pending.Count){
        $folder=$pending.Pop();$folders++;if($folders -gt 8192){throw 'Legacy save folder count exceeds safety limit'}
        if((Get-Item -LiteralPath $folder).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Legacy save folders cannot contain links/junctions'}
        foreach($file in Get-ChildItem -LiteralPath $folder -Force){
            if($file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Legacy save folders cannot contain links/junctions'}
            if($file.PSIsContainer){$pending.Push($file.FullName);continue}
            $key=$file.FullName.Substring($source.Length+1).Replace('\','/')
            $total+=10+[Text.Encoding]::UTF8.GetByteCount($key)+$file.Length
            if($records.Count -ge 4096 -or $file.Length -gt 64MB -or $total -gt 64MB){throw 'Legacy save exceeds4096 records or64MiB payload limit'}
            $records.Add($key,[IO.File]::ReadAllBytes($file.FullName))
        }
    }
    if(-not $PreferredAccount){
        [string[]]$aliases=@($records.Keys|Where-Object {$_.StartsWith('account/by-open-id/')}|ForEach-Object {$_.Substring(19)})
        [Array]::Sort($aliases,[StringComparer]::Ordinal)
        if($env:AZUREPRO_ACCOUNT -and $aliases -ccontains $env:AZUREPRO_ACCOUNT){$PreferredAccount=$env:AZUREPRO_ACCOUNT}
        elseif($aliases -ccontains 'azure'){$PreferredAccount='azure'}
        elseif($aliases.Count){$PreferredAccount=$aliases[0]}
        else{$PreferredAccount=if($env:AZUREPRO_ACCOUNT){$env:AZUREPRO_ACCOUNT}else{'azure'}}
    }
    return ,([AzureSaveBin]::Build($records,$PreferredAccount))
}
function Open-SaveBinLock([string]$Path) {
    $null=New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force
    try{[IO.File]::Open(($Path+'.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
    catch{throw 'This BIN save is in use. Close its game/server and try again.'}
}
function Write-SaveBinAtomic([string]$Path,[byte[]]$Bytes,[switch]$RefuseExisting) {
    $null=[AzureSaveBin]::Read($Bytes)
    $Path=[IO.Path]::GetFullPath($Path)
    if($RefuseExisting -and (Test-Path -LiteralPath $Path)){throw 'Destination already exists. Saves are never overwritten by this operation.'}
    $null=New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force
    $temp=$Path+'.tmp-'+[guid]::NewGuid().ToString('N')
    try{
        $file=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try{$file.Write($Bytes,0,$Bytes.Length);$file.Flush($true)}finally{$file.Dispose()}
        if(Test-Path -LiteralPath $Path){
            if($RefuseExisting){throw 'Destination appeared during the operation; nothing replaced.'}
            $backupDir=Join-Path (Split-Path $Path -Parent) 'backups';$null=New-Item -ItemType Directory -Path $backupDir -Force
            $backup=Join-Path $backupDir (([IO.Path]::GetFileNameWithoutExtension($Path))+'-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')+'.bin')
            [IO.File]::Replace($temp,$Path,$backup,$true)
            Write-Host "Previous BIN backed up: $backup"
        }else{[IO.File]::Move($temp,$Path)}
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Assert-SaveToolsOffline {
    if(@(Get-Process -Name Azurepro,zetsa-gamesv-jp -ErrorAction SilentlyContinue).Count){throw 'Close the JP game and server before importing, exporting or inspecting its save.'}
}
