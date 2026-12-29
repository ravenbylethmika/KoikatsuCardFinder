# カード部分移植の本体。KoikatsuCardPartTransfer v0.1.1 を写し、身長・頭の大きさ・輪郭・目・鼻と口・耳を足したもの
param(
    [string]$BaseCard,
    [string]$DonorCard,
    [string]$OutputCard = '',
    [string]$GameRoot = 'C:\illusion\Koikatu',
    [switch]$Chest,
    [switch]$Chest1,
    [switch]$Chest2,
    [switch]$Nipples,
    [switch]$UpperBody,
    [switch]$LowerBody,
    [switch]$OverTex1,
    [switch]$Height,
    [switch]$HeadSize,
    [switch]$Outline,
    [switch]$Eyes,
    [switch]$NoseMouth,
    [switch]$Ears,
    [switch]$Fingers,
    [switch]$Hips,
    [switch]$InspectOnly,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
trap { [Console]::Out.WriteLine('エラー: ' + $_.Exception.Message); exit 1 }

if ($PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'このツールは Windows PowerShell 5.1 (powershell.exe) で実行してください。'
}

if (-not $InspectOnly) {
    if ([string]::IsNullOrWhiteSpace($OutputCard)) { throw '出力先を指定してください。' }
    if (-not ($Chest -or $Chest1 -or $Chest2 -or $Nipples -or $UpperBody -or $LowerBody -or $OverTex1 -or $Height -or $HeadSize -or $Outline -or $Eyes -or $NoseMouth -or $Ears -or $Fingers -or $Hips)) { throw '写す項目を選んでください。' }
}
if ($Chest) {
    $Chest1 = $true
    $Chest2 = $true
    $Nipples = $true
}

function Import-GameAssemblies {
    param([string]$Root)

    $managed = Join-Path $Root 'Koikatu_Data\Managed'
    $core = Join-Path $Root 'BepInEx\core'
    $plugins = Join-Path $Root 'BepInEx\plugins'
    $script:AssemblySearchDirs = @(
        $managed,
        $core,
        $plugins,
        (Join-Path $plugins 'KK_BepisPlugins')
    )
    $script:AssemblyResolveHandler = [ResolveEventHandler] {
        param($sender, $eventArgs)
        $simpleName = (New-Object Reflection.AssemblyName($eventArgs.Name)).Name + '.dll'
        foreach ($dir in $script:AssemblySearchDirs) {
            $candidate = Join-Path $dir $simpleName
            if (Test-Path -LiteralPath $candidate) {
                return [Reflection.Assembly]::LoadFrom($candidate)
            }
        }
        return $null
    }
    [AppDomain]::CurrentDomain.add_AssemblyResolve($script:AssemblyResolveHandler)

    foreach ($relative in @(
        'Koikatu_Data\Managed\UnityEngine.dll',
        'Koikatu_Data\Managed\Assembly-CSharp-firstpass.dll',
        'Koikatu_Data\Managed\Assembly-CSharp.dll',
        'BepInEx\core\BepInEx.dll',
        'BepInEx\core\0Harmony.dll',
        'BepInEx\plugins\KK_BepisPlugins\ExtensibleSaveFormat.dll',
        'BepInEx\plugins\KKAPI.dll',
        'BepInEx\plugins\KKABMX.dll',
        'BepInEx\plugins\KK_Plugins\KK_MaterialEditor.dll'
    )) {
        $path = Join-Path $Root $relative
        if (-not (Test-Path -LiteralPath $path) -and $relative -like 'BepInEx\plugins\*') {
            # 入れ方によって置き場所が違うので、名前で探す
            $found = Get-ChildItem -LiteralPath $plugins -Recurse -File -Filter ([IO.Path]::GetFileName($relative)) -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) { $path = $found.FullName; $script:AssemblySearchDirs += $found.DirectoryName }
        }
        if (Test-Path -LiteralPath $path) {
            [void][Reflection.Assembly]::LoadFrom($path)
        } elseif ($relative -notlike '*0Harmony.dll') {
            throw "必要なファイルが見つかりません: $([IO.Path]::GetFileName($relative))（ゲーム本体と、ExtensibleSaveFormat・KKAPI・KKABMX・MaterialEditor が必要です）"
        }
    }
}

function Invoke-GenericStatic {
    param(
        [Type]$DeclaringType,
        [string]$Name,
        [Type]$GenericType,
        [object]$Argument,
        [Type]$ParameterType
    )
    $method = $DeclaringType.GetMethods([Reflection.BindingFlags]'Public,Static') |
        Where-Object {
            $_.Name -eq $Name -and $_.IsGenericMethodDefinition -and
            $_.GetGenericArguments().Count -eq 1 -and
            $_.GetParameters().Count -eq 1 -and
            (!$ParameterType -or $_.GetParameters()[0].ParameterType -eq $ParameterType)
        } | Select-Object -First 1
    if (-not $method) {
        throw "汎用メソッドが見つかりません: $($DeclaringType.FullName).$Name"
    }
    $invokeArgs = New-Object object[] 1
    $invokeArgs[0] = $Argument
    return ,($method.MakeGenericMethod($GenericType).Invoke($null, $invokeArgs))
}

function Get-PngLength {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 12) { throw 'PNGが短すぎます。' }
    $signature = @(137,80,78,71,13,10,26,10)
    for ($i = 0; $i -lt 8; $i++) {
        if ($Bytes[$i] -ne $signature[$i]) { throw 'PNG署名が一致しません。' }
    }
    $pos = 8
    while ($pos + 12 -le $Bytes.Length) {
        $length = ([int]$Bytes[$pos] * 16777216) + ([int]$Bytes[$pos+1] * 65536) +
            ([int]$Bytes[$pos+2] * 256) + [int]$Bytes[$pos+3]
        $type = [Text.Encoding]::ASCII.GetString($Bytes, $pos + 4, 4)
        $pos += 12 + $length
        if ($type -eq 'IEND') { return $pos }
    }
    throw 'PNGのIENDチャンクが見つかりません。'
}

function Read-CardContainer {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $pngLength = Get-PngLength $bytes
    $stream = New-Object IO.MemoryStream -ArgumentList (,$bytes)
    $reader = New-Object IO.BinaryReader($stream)
    try {
        $stream.Position = $pngLength
        $productNo = $reader.ReadInt32()
        $mark = $reader.ReadString()
        $version = $reader.ReadString()
        $facePngLength = $reader.ReadInt32()
        $facePng = $reader.ReadBytes($facePngLength)
        $headerLength = $reader.ReadInt32()
        $headerBytes = $reader.ReadBytes($headerLength)
        $header = Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Deserialize' ([BlockHeader]) $headerBytes ([byte[]])
        $dataLength = $reader.ReadInt64()
        $dataStart = $stream.Position
        $blocks = @{}
        foreach ($info in $header.lstInfo) {
            $stream.Position = $dataStart + $info.pos
            $blocks[$info.name] = $reader.ReadBytes([int]$info.size)
        }
        $tailStart = $dataStart + $dataLength
        if ($tailStart -gt $bytes.LongLength) { throw 'カードのデータ長がファイル末尾を超えています。' }
        $tailLength = [int]($bytes.LongLength - $tailStart)
        $tail = if ($tailLength -gt 0) { New-Object byte[] $tailLength } else { [byte[]]@() }
        if ($tailLength -gt 0) { [Array]::Copy($bytes, $tailStart, $tail, 0, $tailLength) }
        $png = New-Object byte[] $pngLength
        [Array]::Copy($bytes, 0, $png, 0, $pngLength)
        return [pscustomobject]@{
            Path = $Path; Png = $png; ProductNo = $productNo; Mark = $mark; Version = $version
            FacePng = $facePng; Header = $header; Blocks = $blocks; Tail = $tail
        }
    }
    finally {
        $reader.Dispose()
        $stream.Dispose()
    }
}

function Read-ChaFile {
    param($Container)
    $cha = New-Object ChaFile
    $blockName = [ChaFileCustom]::BlockName
    $info = $Container.Header.lstInfo | Where-Object { $_.name -eq $blockName } | Select-Object -First 1
    if (-not $info) { throw "カスタム本体ブロックが見つかりません: $($Container.Path)" }
    $cha.SetCustomBytes([byte[]]$Container.Blocks[$blockName], (New-Object Version($info.version)))
    return $cha
}

function Get-ExtendedDictionary {
    param([byte[]]$Bytes)
    $pluginType = [ExtensibleSaveFormat.PluginData]
    $dictionaryType = [Type]::GetType("System.Collections.Generic.Dictionary``2[[System.String, mscorlib],[$($pluginType.AssemblyQualifiedName)]]")
    if (-not $dictionaryType) {
        $dictionaryType = [System.Collections.Generic.Dictionary[string,ExtensibleSaveFormat.PluginData]]
    }
    return Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Deserialize' $dictionaryType $Bytes ([byte[]])
}

function Get-AbmxModifiers {
    param($ExtendedDictionary)
    $listType = [System.Collections.Generic.List[KKABMX.Core.BoneModifier]]
    $entry = $null
    foreach ($key in $ExtendedDictionary.Keys) {
        if ($key -match 'ABM') { $entry = $ExtendedDictionary[$key]; break }
    }
    if (-not $entry -or -not $entry.data.ContainsKey('boneData')) {
        return [pscustomobject]@{ Key = 'KKABMPlugin.ABMData'; PluginData = $null; Modifiers = [Activator]::CreateInstance($listType) }
    }
    if ($entry.version -ne 2) {
        throw "未対応のABMXカード保存バージョンです: $($entry.version)"
    }
    $mods = Invoke-GenericStatic ([MessagePack.LZ4MessagePackSerializer]) 'Deserialize' $listType ([byte[]]$entry.data['boneData']) ([byte[]])
    return [pscustomobject]@{ Key = $key; PluginData = $entry; Modifiers = $mods }
}

function Get-MaterialEditorData {
    param($ExtendedDictionary)
    $key = 'com.deathweasel.bepinex.materialeditor'
    $propertyListType = [System.Collections.Generic.List[KK_Plugins.MaterialEditor.MaterialEditorCharaController+MaterialTextureProperty]]
    $textureDictionaryType = [System.Collections.Generic.Dictionary[int,byte[]]]
    if (-not $ExtendedDictionary.ContainsKey($key)) {
        return [pscustomobject]@{ Key = $key; PluginData = $null; TextureProperties = [Activator]::CreateInstance($propertyListType); Textures = [Activator]::CreateInstance($textureDictionaryType) }
    }
    $entry = $ExtendedDictionary[$key]
    $properties = if ($entry.data.ContainsKey('MaterialTexturePropertyList') -and $entry.data['MaterialTexturePropertyList']) {
        Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Deserialize' $propertyListType ([byte[]]$entry.data['MaterialTexturePropertyList']) ([byte[]])
    } else {
        , [Activator]::CreateInstance($propertyListType)   # 先頭のカンマが無いと、空の一覧は消えてしまう
    }
    $textures = if ($entry.data.ContainsKey('TextureDictionary') -and $entry.data['TextureDictionary']) {
        Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Deserialize' $textureDictionaryType ([byte[]]$entry.data['TextureDictionary']) ([byte[]])
    } else {
        [Activator]::CreateInstance($textureDictionaryType)
    }
    return [pscustomobject]@{ Key = $key; PluginData = $entry; TextureProperties = $properties; Textures = $textures }
}

function Get-AbmxBoneNamesForCategories {
    param([object[]]$Categories)
    $names = New-Object Collections.Generic.List[string]
    foreach ($meta in [KKABMX.GUI.InterfaceData]::BoneControls) {
        $matched = $false
        foreach ($category in $Categories) {
            if ([object]::ReferenceEquals($meta.Category, $category)) { $matched = $true; break }
        }
        if (-not $matched) { continue }
        if (-not [string]::IsNullOrWhiteSpace($meta.BoneName)) { [void]$names.Add($meta.BoneName) }
        if (-not [string]::IsNullOrWhiteSpace($meta.RightBoneName)) { [void]$names.Add($meta.RightBoneName) }
    }
    return @($names | Sort-Object -Unique)
}

function Test-IsBodyOverTex1Property {
    param($Property)
    if (-not $Property) { return $false }
    if ($Property.ObjectType.ToString() -ne 'Character') { return $false }
    if (-not $Property.Property.Equals('overtex1', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    return @('cf_m_body','cm_m_body','body') -contains $Property.MaterialName.ToLowerInvariant()
}

function Add-MaterialTextureBytes {
    param($TextureDictionary, [byte[]]$TextureBytes)
    $sourceText = [Convert]::ToBase64String($TextureBytes)
    foreach ($key in $TextureDictionary.Keys) {
        if ([Convert]::ToBase64String([byte[]]$TextureDictionary[$key]) -eq $sourceText) {
            return [int]$key
        }
    }
    $newId = 1
    if ($TextureDictionary.Count -gt 0) {
        $newId = ([int]($TextureDictionary.Keys | Measure-Object -Maximum).Maximum) + 1
    }
    $TextureDictionary.Add($newId, $TextureBytes)
    return $newId
}

function Copy-MaterialOverTex1 {
    param($BaseMaterial, $DonorMaterial)
    if (-not $BaseMaterial.PluginData) { throw 'Aカード用のMaterialEditor保存領域を準備できませんでした。' }

    for ($i = $BaseMaterial.TextureProperties.Count - 1; $i -ge 0; $i--) {
        if (Test-IsBodyOverTex1Property $BaseMaterial.TextureProperties[$i]) {
            $BaseMaterial.TextureProperties.RemoveAt($i)
        }
    }

    $propertyType = [KK_Plugins.MaterialEditor.MaterialEditorCharaController+MaterialTextureProperty]
    foreach ($source in $DonorMaterial.TextureProperties) {
        if (-not (Test-IsBodyOverTex1Property $source)) { continue }
        $newTexId = $null
        if ($null -ne $source.TexID) {
            $sourceId = [int]$source.TexID
            if (-not $DonorMaterial.Textures.ContainsKey($sourceId)) {
                throw "BカードのOverTex1テクスチャIDが見つかりません: $sourceId"
            }
            $newTexId = Add-MaterialTextureBytes $BaseMaterial.Textures ([byte[]]$DonorMaterial.Textures[$sourceId])
        }
        $copy = [Runtime.Serialization.FormatterServices]::GetUninitializedObject($propertyType)
        $copy.ObjectType = $source.ObjectType
        $copy.CoordinateIndex = $source.CoordinateIndex
        $copy.Slot = $source.Slot
        $copy.MaterialName = $source.MaterialName
        $copy.Property = $source.Property
        $copy.TexID = $newTexId
        $copy.Offset = $source.Offset
        $copy.OffsetOriginal = $source.OffsetOriginal
        $copy.Scale = $source.Scale
        $copy.ScaleOriginal = $source.ScaleOriginal
        $BaseMaterial.TextureProperties.Add($copy)
    }

    $propertyListType = [System.Collections.Generic.List[KK_Plugins.MaterialEditor.MaterialEditorCharaController+MaterialTextureProperty]]
    $textureDictionaryType = [System.Collections.Generic.Dictionary[int,byte[]]]
    $BaseMaterial.PluginData.data['MaterialTexturePropertyList'] = [byte[]](Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' $propertyListType $BaseMaterial.TextureProperties $null)
    $BaseMaterial.PluginData.data['TextureDictionary'] = [byte[]](Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' $textureDictionaryType $BaseMaterial.Textures $null)
}

function Get-MaterialPropertySubsetBytes {
    param($Properties, [bool]$IncludeOverTex1)
    $listType = [System.Collections.Generic.List[KK_Plugins.MaterialEditor.MaterialEditorCharaController+MaterialTextureProperty]]
    $subset = [Activator]::CreateInstance($listType)
    foreach ($property in $Properties) {
        if ((Test-IsBodyOverTex1Property $property) -eq $IncludeOverTex1) { $subset.Add($property) }
    }
    return ,([byte[]](Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' $listType $subset $null))
}

function Get-ByteHash {
    param([byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','') }
    finally { $sha.Dispose() }
}

function Get-NullableVector2Text {
    param($Value)
    if ($null -eq $Value) { return '<null>' }
    $culture = [Globalization.CultureInfo]::InvariantCulture
    return $Value.x.ToString('R', $culture) + ',' + $Value.y.ToString('R', $culture)
}

function Get-OverTex1Signatures {
    param($MaterialData)
    $signatures = New-Object Collections.Generic.List[string]
    foreach ($property in $MaterialData.TextureProperties) {
        if (-not (Test-IsBodyOverTex1Property $property)) { continue }
        $textureHash = '<none>'
        if ($null -ne $property.TexID) {
            $id = [int]$property.TexID
            if (-not $MaterialData.Textures.ContainsKey($id)) { $textureHash = '<missing>' }
            else { $textureHash = Get-ByteHash ([byte[]]$MaterialData.Textures[$id]) }
        }
        [void]$signatures.Add((@(
            $property.ObjectType, $property.CoordinateIndex, $property.Slot,
            $property.MaterialName.ToLowerInvariant(), $property.Property.ToLowerInvariant(), $textureHash,
            (Get-NullableVector2Text $property.Offset), (Get-NullableVector2Text $property.OffsetOriginal),
            (Get-NullableVector2Text $property.Scale), (Get-NullableVector2Text $property.ScaleOriginal)
        ) -join '|'))
    }
    return @($signatures | Sort-Object)
}

function Write-CardContainer {
    param($Container, [string]$Path)

    $position = [long]0
    foreach ($info in $Container.Header.lstInfo) {
        $block = [byte[]]$Container.Blocks[$info.name]
        if ($null -eq $block) { throw "保存対象ブロックがありません: $($info.name)" }
        $info.pos = $position
        $info.size = [long]$block.LongLength
        $position += $info.size
    }
    $headerBytes = Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' ([BlockHeader]) $Container.Header $null

    $stream = New-Object IO.MemoryStream
    $writer = New-Object IO.BinaryWriter($stream)
    try {
        $writer.Write([byte[]]$Container.Png)
        $writer.Write([int]$Container.ProductNo)
        $writer.Write([string]$Container.Mark)
        $writer.Write([string]$Container.Version)
        $writer.Write([int]$Container.FacePng.Length)
        if ($Container.FacePng.Length -gt 0) { $writer.Write([byte[]]$Container.FacePng) }
        $writer.Write([int]$headerBytes.Length)
        $writer.Write([byte[]]$headerBytes)
        $writer.Write([long]$position)
        foreach ($info in $Container.Header.lstInfo) {
            $writer.Write([byte[]]$Container.Blocks[$info.name])
        }
        if ($null -ne $Container.Tail -and ([byte[]]$Container.Tail).Length -gt 0) {
            $writer.Write([byte[]]$Container.Tail)
        }
        $writer.Flush()
        [IO.File]::WriteAllBytes($Path, $stream.ToArray())
    }
    finally {
        $writer.Dispose()
        $stream.Dispose()
    }
}

function Test-FloatEqual {
    param([single]$A, [single]$B)
    return [Math]::Abs([double]$A - [double]$B) -lt 0.000001
}

function Get-ModifierSubsetBytes {
    param($Modifiers, $TargetSet, [bool]$IncludeTargets)
    $listType = [System.Collections.Generic.List[KKABMX.Core.BoneModifier]]
    $subset = [Activator]::CreateInstance($listType)
    foreach ($modifier in $Modifiers) {
        $isTarget = $TargetSet.ContainsKey($modifier.BoneName)
        if ($isTarget -eq $IncludeTargets) { $subset.Add($modifier) }
    }
    return ,([byte[]](Invoke-GenericStatic ([MessagePack.LZ4MessagePackSerializer]) 'Serialize' $listType $subset $null))
}

Import-GameAssemblies $GameRoot

$baseContainer = Read-CardContainer $BaseCard
$donorContainer = Read-CardContainer $DonorCard
$baseCha = Read-ChaFile $baseContainer
$donorCha = Read-ChaFile $donorContainer

$extendedBlockName = $baseContainer.Header.lstInfo | Where-Object { $_.name -match 'KKEx|Ext' } | Select-Object -First 1 | ForEach-Object { $_.name }
if (-not $extendedBlockName) { throw 'Aカード内の拡張保存ブロックが見つかりません。' }
$donorExtendedBlockName = $donorContainer.Header.lstInfo | Where-Object { $_.name -eq $extendedBlockName } | Select-Object -First 1 | ForEach-Object { $_.name }

$baseExtended = Get-ExtendedDictionary ([byte[]]$baseContainer.Blocks[$extendedBlockName])
$donorExtended = if ($donorExtendedBlockName) { Get-ExtendedDictionary ([byte[]]$donorContainer.Blocks[$donorExtendedBlockName]) } else { [Activator]::CreateInstance($baseExtended.GetType()) }   # 拡張データが無いBは、骨の調整なしとして扱う
$baseAbmx = Get-AbmxModifiers $baseExtended
$donorAbmx = Get-AbmxModifiers $donorExtended
$baseMaterial = Get-MaterialEditorData $baseExtended
$donorMaterial = Get-MaterialEditorData $donorExtended

if ($InspectOnly) {
    'A standard chest: ' + (($baseCha.custom.body.shapeValueBody[4..13] | ForEach-Object { $_.ToString('0.000000') }) -join ', ')
    'B standard chest: ' + (($donorCha.custom.body.shapeValueBody[4..13] | ForEach-Object { $_.ToString('0.000000') }) -join ', ')
    'A ABMX key: ' + $baseAbmx.Key
    'B ABMX key: ' + $donorAbmx.Key
    'A ABMX bones:'
    $baseAbmx.Modifiers | ForEach-Object { $_.BoneName } | Sort-Object -Unique
    'B ABMX bones:'
    $donorAbmx.Modifiers | ForEach-Object { $_.BoneName } | Sort-Object -Unique
    'A extended keys:'
    foreach ($key in ($baseExtended.Keys | Sort-Object)) {
        $entry = $baseExtended[$key]
        $dataKeys = if ($entry -and $entry.data) { @($entry.data.Keys | Sort-Object) -join ', ' } else { '' }
        "  $key (v$($entry.version)): $dataKeys"
    }
    'B extended keys:'
    foreach ($key in ($donorExtended.Keys | Sort-Object)) {
        $entry = $donorExtended[$key]
        $dataKeys = if ($entry -and $entry.data) { @($entry.data.Keys | Sort-Object) -join ', ' } else { '' }
        "  $key (v$($entry.version)): $dataKeys"
    }
    'A MaterialEditor texture properties:'
    $baseMaterial.TextureProperties | ForEach-Object {
        "  object=$($_.ObjectType) slot=$($_.Slot) material=$($_.MaterialName) property=$($_.Property) tex=$($_.TexID)"
    }
    'B MaterialEditor texture properties:'
    $donorMaterial.TextureProperties | ForEach-Object {
        "  object=$($_.ObjectType) slot=$($_.Slot) material=$($_.MaterialName) property=$($_.Property) tex=$($_.TexID)"
    }
    'KKABMX body category map:'
    foreach ($meta in [KKABMX.GUI.InterfaceData]::BoneControls) {
        if ($meta.Category.CategoryName -eq '01_BodyTop') {
            "  category=$($meta.Category.SubCategoryName) bone=$($meta.BoneName) right=$($meta.RightBoneName)"
        }
    }
    exit 0
}

$baseFullPath = [IO.Path]::GetFullPath($BaseCard)
$donorFullPath = [IO.Path]::GetFullPath($DonorCard)
$outputFullPath = [IO.Path]::GetFullPath($OutputCard)
if ($outputFullPath -eq $baseFullPath -or $outputFullPath -eq $donorFullPath) {
    throw '原本保護のため、出力先にAカードまたはBカード自身は指定できません。'
}
if ((Test-Path -LiteralPath $OutputCard) -and -not $Force) {
    throw "出力先が既に存在します。上書きする場合だけ -Force を付けてください: $OutputCard"
}

$baseHashBefore = (Get-FileHash -LiteralPath $BaseCard -Algorithm SHA256).Hash
$donorHashBefore = (Get-FileHash -LiteralPath $DonorCard -Algorithm SHA256).Hash

$selectedShapeIndices = New-Object Collections.Generic.List[int]
$selectedCategories = New-Object Collections.Generic.List[object]
$selectionLabels = New-Object Collections.Generic.List[string]

if ($Chest1) {
    foreach ($index in 4..10) { if (-not $selectedShapeIndices.Contains($index)) { $selectedShapeIndices.Add($index) } }
    $selectionLabels.Add('胸1（標準）')
}
if ($Chest2) {
    $selectedCategories.Add([KKABMX.GUI.InterfaceData]::BodyBreast2)
    $selectionLabels.Add('胸2（ABMX）')
}
if ($Nipples) {
    foreach ($index in 11..13) { if (-not $selectedShapeIndices.Contains($index)) { $selectedShapeIndices.Add($index) } }
    $selectedCategories.Add([KKABMX.GUI.InterfaceData]::BodyNipples)
    $selectionLabels.Add('乳首（標準＋ABMX）')
}
if ($UpperBody) {
    foreach ($index in (@(2,3) + @(14..25) + @(37..43))) {
        if (-not $selectedShapeIndices.Contains($index)) { $selectedShapeIndices.Add($index) }
    }
    foreach ($category in @(
        [KKABMX.GUI.InterfaceData]::BodyUpper,
        [KKABMX.GUI.InterfaceData]::BodyUpper2,
        [KKABMX.GUI.InterfaceData]::BodyArm2,
        [KKABMX.GUI.InterfaceData]::BodyForearms,
        [KKABMX.GUI.InterfaceData]::BodyHands
    )) { $selectedCategories.Add($category) }
    $selectionLabels.Add('上半身・腕')
}
if ($LowerBody) {
    foreach ($index in 26..36) { if (-not $selectedShapeIndices.Contains($index)) { $selectedShapeIndices.Add($index) } }
    foreach ($category in @(
        [KKABMX.GUI.InterfaceData]::BodyLower,
        [KKABMX.GUI.InterfaceData]::BodyLower2,
        [KKABMX.GUI.InterfaceData]::BodyThighs,
        [KKABMX.GUI.InterfaceData]::BodyFeet
    )) { $selectedCategories.Add($category) }
    $selectionLabels.Add('下半身')
}
if ($OverTex1) { $selectionLabels.Add('Material OverTex1') }

# ---- 追加した項目。顔の数値は shapeValueFace、骨はABMXの画面にある骨の名前で分ける ----
$selectedFaceIndices = New-Object Collections.Generic.List[int]
$bonePatterns = New-Object Collections.Generic.List[string]
if ($Height)    { $selectedShapeIndices.Add(0); $bonePatterns.Add('^cf_n_height$'); $selectionLabels.Add('身長') }
if ($HeadSize)  { $selectedShapeIndices.Add(1); $bonePatterns.Add('^(cf_s_head|cf_hit_head)$'); $selectionLabels.Add('頭の大きさ') }
if ($Outline)   { foreach ($i in 0..18) { $selectedFaceIndices.Add($i) }; $bonePatterns.Add('^cf_J_(Face|Chin|Cheek)'); $selectionLabels.Add('輪郭') }
if ($Eyes)      { foreach ($i in 19..37) { $selectedFaceIndices.Add($i) }; $bonePatterns.Add('^cf_J_(Mayu|Eye)'); $selectionLabels.Add('眉・目') }
if ($NoseMouth) { foreach ($i in 38..46) { $selectedFaceIndices.Add($i) }; $bonePatterns.Add('^cf_J_(Nose|Mouth|megane)'); $selectionLabels.Add('鼻・口') }
if ($Ears)      { foreach ($i in 47..51) { $selectedFaceIndices.Add($i) }; $bonePatterns.Add('^cf_J_Ear'); $selectionLabels.Add('耳') }
foreach ($index in $selectedFaceIndices) { $baseCha.custom.face.shapeValueFace[$index] = $donorCha.custom.face.shapeValueFace[$index] }

foreach ($index in $selectedShapeIndices) {
    $baseCha.custom.body.shapeValueBody[$index] = $donorCha.custom.body.shapeValueBody[$index]
}
if ($Chest1) {
    $baseCha.custom.body.bustSoftness = $donorCha.custom.body.bustSoftness
    $baseCha.custom.body.bustWeight = $donorCha.custom.body.bustWeight
}
if ($Nipples) {
    $baseCha.custom.body.nipId = $donorCha.custom.body.nipId
    $baseCha.custom.body.nipColor = $donorCha.custom.body.nipColor
    $baseCha.custom.body.nipGlossPower = $donorCha.custom.body.nipGlossPower
    $baseCha.custom.body.areolaSize = $donorCha.custom.body.areolaSize
}
if ($selectedShapeIndices.Count -gt 0 -or $selectedFaceIndices.Count -gt 0) {
    $baseContainer.Blocks[[ChaFileCustom]::BlockName] = [byte[]]$baseCha.GetCustomBytes()
}

$targetSet = @{}
foreach ($name in (Get-AbmxBoneNamesForCategories $selectedCategories.ToArray())) { $targetSet[$name] = $true }
$knownBones = @{}
foreach ($meta in [KKABMX.GUI.InterfaceData]::BoneControls) {
    foreach ($name in @($meta.BoneName, $meta.RightBoneName)) {
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $knownBones[$name] = $true
        foreach ($pattern in $bonePatterns) { if ($name -match $pattern) { $targetSet[$name] = $true } }
    }
}
if ($Fingers -or $Hips) {
    # ABMXの通常画面に無い骨なので、名前で直接指定する
    $extraPatterns = @()
    if ($Fingers) { $selectionLabels.Add('指'); $extraPatterns += '^cf_j_(thumb|index|middle|ring|little)\d+_[LR]$' }
    if ($Hips) { $selectionLabels.Add('腰の付け根'); $extraPatterns += '^cf_j_hips$' }
    foreach ($modifier in @($baseAbmx.Modifiers) + @($donorAbmx.Modifiers)) {
        foreach ($pattern in $extraPatterns) { if ($modifier -and $modifier.BoneName -match $pattern) { $targetSet[$modifier.BoneName] = $true } }
    }
}
$copiedAbmxBones = New-Object Collections.Generic.List[string]
if ($targetSet.Count -gt 0) {
    if (-not $baseAbmx.PluginData) {
        $newAbmxData = New-Object ExtensibleSaveFormat.PluginData
        $newAbmxData.version = 2
        $baseExtended[$baseAbmx.Key] = $newAbmxData
        $baseAbmx.PluginData = $newAbmxData
    }
    for ($i = $baseAbmx.Modifiers.Count - 1; $i -ge 0; $i--) {
        if ($targetSet.ContainsKey($baseAbmx.Modifiers[$i].BoneName)) { $baseAbmx.Modifiers.RemoveAt($i) }
    }
    foreach ($modifier in $donorAbmx.Modifiers) {
        if ($targetSet.ContainsKey($modifier.BoneName)) {
            $baseAbmx.Modifiers.Add($modifier)
            [void]$copiedAbmxBones.Add($modifier.BoneName)
        }
    }
    $listType = [System.Collections.Generic.List[KKABMX.Core.BoneModifier]]
    $baseAbmx.PluginData.data['boneData'] = [byte[]](Invoke-GenericStatic ([MessagePack.LZ4MessagePackSerializer]) 'Serialize' $listType $baseAbmx.Modifiers $null)
}

if ($OverTex1) {
    if (-not $baseMaterial.PluginData) {
        $newMaterialData = New-Object ExtensibleSaveFormat.PluginData
        $newMaterialData.version = 0
        foreach ($dataKey in @(
            'TextureDictionary','RendererPropertyList','MaterialFloatPropertyList','MaterialKeywordPropertyList',
            'MaterialColorPropertyList','MaterialTexturePropertyList','MaterialShaderList','MaterialCopyList'
        )) { $newMaterialData.data[$dataKey] = $null }
        $baseExtended[$baseMaterial.Key] = $newMaterialData
        $baseMaterial.PluginData = $newMaterialData
    }
    Copy-MaterialOverTex1 $baseMaterial $donorMaterial
}

if ($targetSet.Count -gt 0 -or $OverTex1) {
    $dictionaryType = $baseExtended.GetType()
    $baseContainer.Blocks[$extendedBlockName] = [byte[]](Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' $dictionaryType $baseExtended $null)
}

# 確認が全部通るまでは「検証中」に置く。失敗したカードは出力先に出さない
$finalCard = $outputFullPath
$OutputCard = Join-Path ([IO.Path]::GetDirectoryName($outputFullPath)) ('検証中\' + [Guid]::NewGuid().ToString('N') + '.png')
[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($OutputCard))
Write-CardContainer $baseContainer $OutputCard

# 再読込検証
$outputContainer = Read-CardContainer $OutputCard
$outputCha = Read-ChaFile $outputContainer
$outputExtended = Get-ExtendedDictionary ([byte[]]$outputContainer.Blocks[$extendedBlockName])
$outputAbmx = Get-AbmxModifiers $outputExtended
$originalBaseContainer = Read-CardContainer $BaseCard
$originalBaseCha = Read-ChaFile $originalBaseContainer
$originalBaseExtended = Get-ExtendedDictionary ([byte[]]$originalBaseContainer.Blocks[$extendedBlockName])
$originalBaseAbmx = Get-AbmxModifiers $originalBaseExtended
$originalBaseMaterial = Get-MaterialEditorData $originalBaseExtended
$outputMaterial = Get-MaterialEditorData $outputExtended

$nativeCha = New-Object ChaFile
$nativeLoadMethod = [ChaFile].GetMethod(
    'LoadFile',
    [Reflection.BindingFlags]'Instance,NonPublic',
    $null,
    [Type[]]@([string],[bool],[bool]),
    $null
)
if (-not $nativeLoadMethod.Invoke($nativeCha, @($OutputCard, $false, $false))) {
    throw '検証失敗: ゲーム本体のChaFile.LoadFileで出力カードを再読込できません。'
}

foreach ($index in $selectedShapeIndices) {
    if (-not (Test-FloatEqual $outputCha.custom.body.shapeValueBody[$index] $donorCha.custom.body.shapeValueBody[$index])) {
        throw "検証失敗: shapeValueBody[$index] がBと一致しません。"
    }
}
foreach ($index in $selectedFaceIndices) {
    if (-not (Test-FloatEqual $outputCha.custom.face.shapeValueFace[$index] $donorCha.custom.face.shapeValueFace[$index])) { throw "検証失敗: shapeValueFace[$index] がBと一致しません。" }
}
if ($Chest1) {
    foreach ($property in 'bustSoftness','bustWeight') {
        if (-not (Test-FloatEqual $outputCha.custom.body.$property $donorCha.custom.body.$property)) {
            throw "検証失敗: $property がBと一致しません。"
        }
    }
}
if ($Nipples) {
    foreach ($property in 'nipGlossPower','areolaSize') {
        if (-not (Test-FloatEqual $outputCha.custom.body.$property $donorCha.custom.body.$property)) {
            throw "検証失敗: $property がBと一致しません。"
        }
    }
    if ($outputCha.custom.body.nipId -ne $donorCha.custom.body.nipId) { throw '検証失敗: nipId がBと一致しません。' }
    if (-not $outputCha.custom.body.nipColor.Equals($donorCha.custom.body.nipColor)) {
        throw '検証失敗: nipColor がBと一致しません。'
    }
}

if ($targetSet.Count -gt 0) {
    $expectedTargetBones = @($donorAbmx.Modifiers | Where-Object { $targetSet.ContainsKey($_.BoneName) } | ForEach-Object { $_.BoneName } | Sort-Object -Unique)
    $actualTargetBones = @($outputAbmx.Modifiers | Where-Object { $targetSet.ContainsKey($_.BoneName) } | ForEach-Object { $_.BoneName } | Sort-Object -Unique)
    if (($expectedTargetBones -join "`n") -ne ($actualTargetBones -join "`n")) {
        throw '検証失敗: 出力の対象ABMX骨一覧がBと一致しません。'
    }
    $expectedTargetBytes = Get-ModifierSubsetBytes $donorAbmx.Modifiers $targetSet $true
    $actualTargetBytes = Get-ModifierSubsetBytes $outputAbmx.Modifiers $targetSet $true
    if ([Convert]::ToBase64String($expectedTargetBytes) -ne [Convert]::ToBase64String($actualTargetBytes)) {
        throw '検証失敗: 出力の対象ABMX値がBと一致しません。'
    }
    $expectedOtherAbmxBytes = Get-ModifierSubsetBytes $originalBaseAbmx.Modifiers $targetSet $false
    $actualOtherAbmxBytes = Get-ModifierSubsetBytes $outputAbmx.Modifiers $targetSet $false
    if ([Convert]::ToBase64String($expectedOtherAbmxBytes) -ne [Convert]::ToBase64String($actualOtherAbmxBytes)) {
        throw '検証失敗: 対象外のABMX値がAから変化しました。'
    }
}

if ($OverTex1) {
    $expectedSignatures = @(Get-OverTex1Signatures $donorMaterial)
    $actualSignatures = @(Get-OverTex1Signatures $outputMaterial)
    if (($expectedSignatures -join "`n") -ne ($actualSignatures -join "`n")) {
        throw '検証失敗: Material OverTex1がBと一致しません。'
    }
    $expectedOtherMaterial = Get-MaterialPropertySubsetBytes $originalBaseMaterial.TextureProperties $false
    $actualOtherMaterial = Get-MaterialPropertySubsetBytes $outputMaterial.TextureProperties $false
    if ([Convert]::ToBase64String($expectedOtherMaterial) -ne [Convert]::ToBase64String($actualOtherMaterial)) {
        throw '検証失敗: OverTex1以外のMaterialテクスチャ設定がAから変化しました。'
    }
    foreach ($key in $originalBaseMaterial.Textures.Keys) {
        if (-not $outputMaterial.Textures.ContainsKey($key) -or
            [Convert]::ToBase64String([byte[]]$originalBaseMaterial.Textures[$key]) -ne [Convert]::ToBase64String([byte[]]$outputMaterial.Textures[$key])) {
            throw "検証失敗: AのMaterialテクスチャ辞書が変化しました: $key"
        }
    }
    if ($originalBaseMaterial.PluginData) {
        foreach ($dataKey in $originalBaseMaterial.PluginData.data.Keys) {
            if ($dataKey -in @('MaterialTexturePropertyList','TextureDictionary')) { continue }
            $aValue = $originalBaseMaterial.PluginData.data[$dataKey]
            $oValue = $outputMaterial.PluginData.data[$dataKey]
            if ($null -eq $aValue -and $null -eq $oValue) { continue }
            if ($aValue -is [byte[]] -and $oValue -is [byte[]]) {
                if ([Convert]::ToBase64String([byte[]]$aValue) -eq [Convert]::ToBase64String([byte[]]$oValue)) { continue }
            } elseif ($aValue -eq $oValue) { continue }
            throw "検証失敗: OverTex1以外のMaterialEditorデータが変化しました: $dataKey"
        }
    }
}

$originalExtendedKeys = @($originalBaseExtended.Keys | Sort-Object)
$outputExtendedKeys = @($outputExtended.Keys | Sort-Object)
$allowedNewExtendedKeys = New-Object Collections.Generic.List[string]
if ($targetSet.Count -gt 0 -and -not $originalBaseAbmx.PluginData) { $allowedNewExtendedKeys.Add($baseAbmx.Key) }
if ($OverTex1 -and -not $originalBaseMaterial.PluginData) { $allowedNewExtendedKeys.Add($baseMaterial.Key) }
foreach ($key in $originalExtendedKeys) {
    if ($outputExtendedKeys -notcontains $key) { throw "検証失敗: Aの拡張保存データが消えました: $key" }
}
foreach ($key in $outputExtendedKeys) {
    if ($originalExtendedKeys -notcontains $key -and $allowedNewExtendedKeys -notcontains $key) {
        throw "検証失敗: 意図しない拡張保存データが増えました: $key"
    }
}
foreach ($key in $originalExtendedKeys) {
    if ($targetSet.Count -gt 0 -and $key -eq $originalBaseAbmx.Key) { continue }
    if ($OverTex1 -and $key -eq $originalBaseMaterial.Key) { continue }
    $originalPluginBytes = [byte[]](Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' ([ExtensibleSaveFormat.PluginData]) $originalBaseExtended[$key] $null)
    $outputPluginBytes = [byte[]](Invoke-GenericStatic ([MessagePack.MessagePackSerializer]) 'Serialize' ([ExtensibleSaveFormat.PluginData]) $outputExtended[$key] $null)
    if ([Convert]::ToBase64String($originalPluginBytes) -ne [Convert]::ToBase64String($outputPluginBytes)) {
        throw "検証失敗: KKABMX以外の拡張保存データがAから変化しました: $key"
    }
}

# 出力の対象値をAへ戻したとき、CustomブロックがAとバイト一致することを確認する。
foreach ($index in $selectedShapeIndices) {
    $outputCha.custom.body.shapeValueBody[$index] = $originalBaseCha.custom.body.shapeValueBody[$index]
}
foreach ($index in $selectedFaceIndices) { $outputCha.custom.face.shapeValueFace[$index] = $originalBaseCha.custom.face.shapeValueFace[$index] }
if ($Chest1) {
    $outputCha.custom.body.bustSoftness = $originalBaseCha.custom.body.bustSoftness
    $outputCha.custom.body.bustWeight = $originalBaseCha.custom.body.bustWeight
}
if ($Nipples) {
    $outputCha.custom.body.nipId = $originalBaseCha.custom.body.nipId
    $outputCha.custom.body.nipColor = $originalBaseCha.custom.body.nipColor
    $outputCha.custom.body.nipGlossPower = $originalBaseCha.custom.body.nipGlossPower
    $outputCha.custom.body.areolaSize = $originalBaseCha.custom.body.areolaSize
}
$restoredCustomBytes = [byte[]]$outputCha.GetCustomBytes()
$originalCustomBytes = [byte[]]$originalBaseCha.GetCustomBytes()
if ([Convert]::ToBase64String($restoredCustomBytes) -ne [Convert]::ToBase64String($originalCustomBytes)) {
    throw '検証失敗: 選んだ項目以外のCustom値がAから変化しました。'
}

foreach ($info in $baseContainer.Header.lstInfo) {
    if ($info.name -ne [ChaFileCustom]::BlockName -and $info.name -ne $extendedBlockName) {
        $aBytes = [byte[]]$baseContainer.Blocks[$info.name]
        $oBytes = [byte[]]$outputContainer.Blocks[$info.name]
        if ($aBytes.Length -ne $oBytes.Length -or [Convert]::ToBase64String($aBytes) -ne [Convert]::ToBase64String($oBytes)) {
            throw "検証失敗: 対象外ブロックが変化しました: $($info.name)"
        }
    }
}

$baseHashAfter = (Get-FileHash -LiteralPath $BaseCard -Algorithm SHA256).Hash
$donorHashAfter = (Get-FileHash -LiteralPath $DonorCard -Algorithm SHA256).Hash
if ($baseHashBefore -ne $baseHashAfter -or $donorHashBefore -ne $donorHashAfter) {
    throw '検証失敗: 元のカードのハッシュが変化しました。'
}

if (Test-Path -LiteralPath $finalCard) { throw "同じ名前のカードができていたため中止しました: $finalCard" }
[IO.File]::Move($OutputCard, $finalCard); $OutputCard = $finalCard
'作成完了: ' + $OutputCard
'A SHA256（不変）: ' + $baseHashAfter
'B SHA256（不変）: ' + $donorHashAfter
'出力 SHA256: ' + (Get-FileHash -LiteralPath $OutputCard -Algorithm SHA256).Hash
'移植項目: ' + ($selectionLabels -join ', ')
'Bから移したABMX骨: ' + (($copiedAbmxBones | Sort-Object -Unique) -join ', ')
$other = @($donorAbmx.Modifiers | Where-Object { -not $knownBones.ContainsKey($_.BoneName) -and -not $targetSet.ContainsKey($_.BoneName) } | ForEach-Object { $_.BoneName } | Sort-Object -Unique)
if ($other.Count -gt 0) { '写していない骨（どの項目にも入らない調整）: ' + ($other -join ', ') }
