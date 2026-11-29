$ErrorActionPreference = "Stop"
function Expand-Template {
  param($Template, $Vars)
  return [regex]::Replace($Template, '\{\{(.+?)\}\}', {
    param($Match)
    $Var = $Match.Groups[1].Value
    if ($Vars.ContainsKey($Var)) { $Vars[$Var] } else { $Match.Value }
  })
}

function Get-Labels {
  param($XMLFile, $KeyPattern, $LabelPattern, $PreferLabelName)
  try {
    [xml]$XML = Get-Content -Path $XMLFile.FullName -Encoding utf8
  }
  catch {
    Write-Warning "Failed to read $XMLFile"
    return
  }
  if (-not $XML) { return }
  $KeyNames = @{}
  foreach ($Node in $XML.SelectNodes("/LanguageData/*")) {
    if ($Node.Name -notmatch "^($KeyPattern)\.($LabelPattern)$") { continue }
    $KeyName = $Matches[1]
    $LabelName = $Matches[2]
    $prevSibling = $Node.PreviousSibling
    if (-not $prevSibling) { continue }
    if ($prevSibling.NodeType -ne 'Comment') { continue }
    if ($prevSibling.Value.Trim() -notmatch '^EN: (.*)$') { continue }
    $Label = [PSCustomObject]@{
      English = $Matches[1]
      Translation = $Node.InnerText.Trim()
    }
    if (-not $PreferLabelName) { $Label }
    if ($KeyNames[$KeyName] -and $LabelName -ne $PreferLabelName) { continue }
    $KeyNames[$KeyName] = $Label
  }
  if ($PreferLabelName) { $KeyNames.Values }
}

function New-TableRow {
  $Fields = foreach ($Field in $args) { "<td>$Field</td>" }
  return "<tr>$Fields</tr>"
}

function Get-DLCs {
  param($Path)
  Get-ChildItem -Path $Path -Directory | ForEach-Object {
    $AboutPath = "$($_.FullName)\About\About.xml"
    if (Test-Path $AboutPath) {
      [xml]$AboutXml = Get-Content -Path $AboutPath -Raw -Encoding utf8
      $appId = [int]$AboutXml.ModMetaData.steamAppId
      $_ | Add-Member -NotePropertyName 'SteamAppId' -NotePropertyValue $appId -PassThru
    }
  } | Sort-Object SteamAppId
}

function ConvertTo-WikiIdAttr { # Similar to MediaWiki's escapeIdInternal()
  param($Id, $Mode)
  switch ($Mode) {
    'html5' {
      return $Id -replace "[\t\n\f\r ]", "_"
    }
    'legacy' {
      $Id = [System.Uri]::EscapeDataString(($Id -replace ' ', '_'))
      return ($Id -replace '%3A', ':') -replace '%', '.'
    }
  }
}

function ConvertTo-WikiTitle {
  param($String)
  $String = $String -replace ' ', '_'
  $String = [System.Uri]::EscapeDataString($String)
  $String = $String -replace '%2F', '/' -replace '%3A', ':'
  $String
}

function ConvertTo-SentenceCase {
  param($String)
  $String.Substring(0, 1).ToUpper() + $String.Substring(1)
}

function New-Def {
  param($Name, $KeyPattern = "\w+", $LabelPattern = "label", $WikiPage, $PreferLabel)
  $PSBoundParameters['KeyPattern'] = $KeyPattern
  $PSBoundParameters['LabelPattern'] = $LabelPattern
  @{} + $PSBoundParameters
}

git submodule update --init --remote --force
git -C website checkout -B main origin/main
$Root = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
$NodeJSInstalled = Get-Command node -ErrorAction SilentlyContinue
winget install -e --id OpenJS.NodeJS.LTS --accept-package-agreements --accept-source-agreements
if (-not $NodeJSInstalled) { $env:Path = "C:\Program Files\nodejs;" + $env:Path }
npm install --prefix "$Root" --no-fund
$OutputDir = "$Root\website"
$SteamPath = (Get-ItemProperty -Path "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam").InstallPath
$GamePath = "$SteamPath\steamapps\common\RimWorld"
$GameWikiUrl = "https://rimworldwiki.com"
$GameVersion = Get-Content -Path "$GamePath\Version.txt"
$DLCs = Get-DLCs "$GamePath\Data"
$Timestamp = [DateTime]::UtcNow.ToString("yyyy-MM-dd HH:mm:ss 'UTC'")
$Glossaries = @{}

$Defs = @(
  New-Def "Thing"
  New-Def "ResearchProject" -WikiPage "Research"
  New-Def "Stat"
  New-Def "Ability"
  New-Def "Incident"
  New-Def "Biome" -WikiPage "Biomes"
  New-Def "Skill" -WikiPage "Skills"
  New-Def "Hediff" -WikiPage "Hediffs"
  New-Def "Trait" -KeyPattern ".+" -WikiPage "Traits"
  New-Def "RoyalTitle" -WikiPage "Titles"
  New-Def "WeaponTrait"
  New-Def "Meme" -WikiPage "Memes"
  New-Def "Gene" -WikiPage "Genes"
  New-Def "Xenotype"
  New-Def "PsychicRitual" -WikiPage "Psychic_rituals"
  New-Def "Landmark" -WikiPage "Landmarks"
  New-Def "WorkType" -LabelPattern "labelShort" -WikiPage "Work"
  New-Def "Faction"
  New-Def "RoomRole"
  New-Def "MentalState" -LabelPattern "label|beginLetterLabel" -PreferLabel "beginLetterLabel" -WikiPage "Mental_break"
)

$CacheFile = "wiki_titles.txt"
Write-Host "Retrieving RimWorld Wiki titles from $GameWikiUrl... " -NoNewline
$TitleMap = @{}
try {
  $Headers = @{"User-Agent" = "https://github.com/rw-t9n"}
  foreach ($apfilterredir in @("redirects", "nonredirects")) {
    $apcontinue = $null
    do {
      $uri = "$GameWikiUrl/api.php?action=query&list=allpages&apfilterredir=$apfilterredir&aplimit=max&format=json"
      if ($apcontinue) { $uri += "&apcontinue=$([System.Uri]::EscapeDataString($apcontinue))" }
      $Res = Invoke-RestMethod -Uri $uri -Headers $Headers
      foreach ($p in $Res.query.allpages) { $TitleMap[$p.title] = $p.title }
      $apcontinue = $Res.continue.apcontinue
    } while ($apcontinue)
  }
  Write-Host "$($TitleMap.PSBase.Count) retrieved and stored in $CacheFile"
  $TitleMap.Values | Set-Content $CacheFile -Encoding UTF8
}
catch {
  $TitleMap.Clear()
  Write-Host "failed"
  Write-Warning $_.Exception.Message
  Write-Host "Retrieving RimWorld Wiki titles from $CacheFile... " -NoNewline
  try {
    Get-Content $CacheFile -Encoding UTF8 | ForEach-Object { if ($_) { $TitleMap[$_] = $_ } }
    Write-Host "$($TitleMap.PSBase.Count) retrieved"
  }
  catch {
    Write-Host "failed"
    Write-Warning $_.Exception.Message
    if ((Read-Host "Continue? (y/n)") -eq "n") { exit 1 }
  }
}

$TempPath = "$([System.IO.Path]::GetTempPath())\$([System.IO.Path]::GetFileNameWithoutExtension($PSCommandPath))"
Remove-Item -Path $TempPath -Recurse -EA SilentlyContinue
$TempRoot = New-Item -ItemType Directory -Path $TempPath
Write-Host "Temp folder: $TempRoot"

foreach ($Language in Get-ChildItem -Path "$GamePath\Data\Core\Languages") {
  if ($Language.BaseName -notmatch '^(.+?)\s*\((.+)\)$') { continue }
  # if ($Language.BaseName -ne 'German (Deutsch)') { continue }
  $Glossary = $Glossaries[$Language.Name] = @{}
  $Glossary.EnglishName = $Matches[1]
  $Glossary.NativeName = $Matches[2]
  $Glossary.Rows = @()
  $Glossary.BaseNameKebabCase = ($Glossary.EnglishName -creplace '(?<!^)([A-Z])', '-$1').ToLower()
  $TempLang = New-Item -ItemType Directory -Path "$TempRoot\$($Glossary.EnglishName)"
  Write-Host ""
  Write-Host "$Language"
  Write-Host "----------------------"
  $EntryId = 0
  $TempTar = "$TempLang\temp.tar"
  $GlossaryEntries = foreach ($DLC in $DLCs) {
    $TransFilePath = "$GamePath\Data\$DLC\Languages\$Language"
    if (!(Test-Path $TransFilePath)) { continue }
    $TransFile = Get-Item $TransFilePath
    Write-Host "Processing $DLC..."
    if ($TransFile.Extension -eq '.tar') {
      Copy-Item -Path $TransFile.FullName -Destination $TempTar -Force
      $TransFileTemp = New-Item -ItemType Directory -Path "$TempLang\$DLC"
      tar -xf $TempTar -C $TransFileTemp.FullName
      $TransFile = $TransFileTemp
    }
    if ($DLC.BaseName -eq 'Core') {
      $LanguageInfoPath = "$($TransFile.FullName)\LanguageInfo.xml"
      [xml]$LanguageInfoXml = Get-Content -Path $LanguageInfoPath -Raw -Encoding utf8
      $Glossary.EnglishNameFriendly = $LanguageInfoXml.LanguageInfo.friendlyNameEnglish
      $Glossary.NativeNameFriendly = $LanguageInfoXml.LanguageInfo.friendlyNameNative
    }
    # Collect glossary entries:
    foreach ($Def in $Defs) {
      $Path = "$($TransFile.FullName)\DefInjected\$($Def.Name)Def"
      if (!(Test-Path $Path)) { continue }
      $XMLs = Get-ChildItem -Path $Path -Filter "*.xml" -Recurse
      foreach ($XML in $XMLs) {
        if ($XML.BaseName -eq 'ImpliedDefs') { continue }
        if ($XML.BaseName -like 'Ethereal_*') { continue }
        foreach ($Label in (Get-Labels $XML $Def.KeyPattern $Def.LabelPattern $Def.PreferLabel)) {
          if ($Label.English -eq 'Mote') { continue }
          if ($Label.Translation -eq 'TODO') { continue }
          [PSCustomObject]@{
            Id = $EntryId++
            English = $Label.English
            Translation = $Label.Translation
            DLC = $DLC.BaseName
            Def = $Def
          }
        }
      }
    }
  }
  # Create table rows:
  $Rows = foreach ($Entry in ($GlossaryEntries | Sort-Object English, Id)) {
    $DefNameFriendly = ($Entry.Def.Name -creplace '(?<!^)([A-Z])', '&nbsp;$1').ToLower()
    $Page = if ($Entry.Def.WikiPage) {
      $IdAttr = ConvertTo-WikiIdAttr $Entry.English 'legacy'
      "$($Entry.Def.WikiPage)#$(ConvertTo-SentenceCase $IdAttr)"
    }
    elseif ($TitleMap.ContainsKey($Entry.English)) {
      ConvertTo-WikiTitle $TitleMap[$Entry.English]
    }
    else {
      "Special:Search/$([System.Uri]::EscapeDataString($Entry.English))"
    }
    $EnglishLink = "<a href=""$GameWikiUrl/wiki/$Page"">$($Entry.English)</a>"
    New-TableRow $EnglishLink $Entry.Translation $DefNameFriendly $Entry.DLC
  }
  $Glossary.Rows = $Rows | Group-Object { $_.ToLowerInvariant() } | ForEach-Object { $_.Group[0] }
}

$GlossaryTemplate = Get-Content -Path "$Root\templates\glossaries\glossary.htm" -Raw -Encoding utf8
$GlossariesIndexTemplate = Get-Content -Path "$Root\templates\glossaries\index.htm" -Raw -Encoding utf8
$Entries = $Glossaries.GetEnumerator() | Sort-Object -Property { $_.Value.EnglishNameFriendly }
$GlossariesIndexRows = foreach ($Entry in $Entries) {
  $Glossary = $Entry.Value
  if ($Glossary.Rows.Count -eq 0) { continue }
  $English = "<a href=""$($Glossary.BaseNameKebabCase).htm"">$($Glossary.EnglishNameFriendly)</a>"
  New-TableRow $English $Glossary.NativeNameFriendly
  $Glossary.Timestamp = $Timestamp
  $Glossary.GameVersion = $GameVersion
  $Path = "$OutputDir\glossaries\$($Glossary.BaseNameKebabCase).htm"
  $Content = Expand-Template $GlossaryTemplate $Glossary
  Set-Content -Path $Path -Value $Content -Encoding utf8
}
$Path = "$OutputDir\glossaries\index.htm"
$Vars = @{Rows = $GlossariesIndexRows; Timestamp = $Timestamp; GameVersion = $GameVersion}
$Content = Expand-Template $GlossariesIndexTemplate $Vars
Set-Content -Path $Path -Value $Content -Encoding utf8
Write-Host ""
Write-Host "Formatting HTML files"
Write-Host "----------------------"
& npx prettier --write --cache --cache-strategy metadata --end-of-line auto "$OutputDir\glossaries\*.*"
Start-Process cmd -ArgumentList "/c rmdir /s /q ""$TempRoot""" -WindowStyle Hidden
