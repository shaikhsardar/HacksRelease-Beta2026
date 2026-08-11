param(
    [int]$MaximumSourceWidth = 1600,
    [ValidateRange(1, 24)][int]$PrefetchThrottle = 12,
    [switch]$UseFallbackForUnavailable
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$assetRoot = Join-Path $projectRoot 'assets\article-images'
$reportPath = Join-Path $projectRoot 'data\image-migration.json'
$fallbackWebPath = '../assets/article-images/hacksrelease-article-fallback.svg'
New-Item -ItemType Directory -Force -Path $assetRoot | Out-Null

$articleFiles = Get-ChildItem -LiteralPath $projectRoot -Directory | Where-Object {
    $_.Name -notin @('assets', 'data', 'tools', '.git') -and (Test-Path (Join-Path $_.FullName 'index.html'))
} | ForEach-Object { Join-Path $_.FullName 'index.html' }

$client = [Net.Http.HttpClient]::new()
$client.Timeout = [TimeSpan]::FromSeconds(30)
$client.DefaultRequestHeaders.UserAgent.ParseAdd('Mozilla/5.0 HacksRelease-Static-Migrator/2.0')
$client.DefaultRequestHeaders.Referrer = [Uri]'https://hacksrelease.com/'
$downloadCache = @{}
$failures = [Collections.Generic.List[object]]::new()
$downloaded = 0; $reused = 0; $rewritten = 0; $remoteRemaining = 0; $fallbackTags = 0

function Get-UrlHash([string]$url) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($url)))).Replace('-', '').Substring(0, 20).ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-Extension([string]$url, [string]$mediaType) {
    $typeMap = @{'image/jpeg'='.jpg';'image/png'='.png';'image/gif'='.gif';'image/webp'='.webp';'image/svg+xml'='.svg';'image/avif'='.avif'}
    if ($typeMap.ContainsKey($mediaType)) { return $typeMap[$mediaType] }
    try { $extension = [IO.Path]::GetExtension(([Uri]$url).AbsolutePath).ToLowerInvariant() } catch { $extension = '' }
    if ($extension -in @('.jpg','.jpeg','.png','.gif','.webp','.svg','.avif')) { return $(if ($extension -eq '.jpeg') { '.jpg' } else { $extension }) }
    return '.img'
}

function Save-RemoteImage([string]$url) {
    if (-not $url -or $url -notmatch '^https?://') { return $null }
    if ($downloadCache.ContainsKey($url)) { return $downloadCache[$url] }
    $hash = Get-UrlHash $url
    $existing = Get-ChildItem -LiteralPath $assetRoot -Filter "$hash.*" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($existing) { $script:reused++; $webPath = '../assets/article-images/' + $existing.Name; $downloadCache[$url] = $webPath; return $webPath }
    if ($UseFallbackForUnavailable) { $downloadCache[$url] = $fallbackWebPath; return $fallbackWebPath }
    try {
        $response = $client.GetAsync($url).GetAwaiter().GetResult()
        if (-not $response.IsSuccessStatusCode) {
            $directStatus = [int]$response.StatusCode
            $response.Dispose()
            $sourceHost = try { ([Uri]$url).Host } catch { '' }
            if ($sourceHost -match '(^|\.)mcafee\.com$') {
                $archiveUrl = 'https://web.archive.org/web/20230000000000id_/' + $url
                $response = $client.GetAsync($archiveUrl).GetAwaiter().GetResult()
                if (-not $response.IsSuccessStatusCode) { throw "Direct HTTP $directStatus; archive HTTP $([int]$response.StatusCode)" }
            } else { throw "HTTP $directStatus" }
        }
        $mediaType = [string]$response.Content.Headers.ContentType.MediaType
        if ($mediaType -and -not $mediaType.StartsWith('image/')) { throw "Unexpected content type $mediaType" }
        $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        if ($bytes.Length -lt 32) { throw 'Empty image response' }
        $name = $hash + (Get-Extension $url $mediaType)
        [IO.File]::WriteAllBytes((Join-Path $assetRoot $name), $bytes)
        $script:downloaded++
        if ($script:downloaded % 50 -eq 0) { Write-Host "Downloaded $($script:downloaded) unique images..." }
        $webPath = '../assets/article-images/' + $name; $downloadCache[$url] = $webPath; return $webPath
    } catch {
        $failures.Add([pscustomobject]@{url=$url;error=$_.Exception.Message}); $downloadCache[$url] = $null; return $null
    }
}

function Get-Attribute([string]$tag, [string]$name) {
    $match = [regex]::Match($tag, '\s' + [regex]::Escape($name) + '=["'']([^"'']+)["'']', 'IgnoreCase')
    if ($match.Success) { return [Net.WebUtility]::HtmlDecode($match.Groups[1].Value) }
    return $null
}

function Select-BestSource([string]$tag, [string]$source) {
    $srcset = Get-Attribute $tag 'srcset'; if (-not $srcset) { return $source }
    $candidates = [Collections.Generic.List[object]]::new()
    foreach ($item in $srcset.Split(',')) { $match=[regex]::Match($item.Trim(),'^(\S+)\s+(\d+)w$'); if($match.Success){$candidates.Add([pscustomobject]@{url=[Net.WebUtility]::HtmlDecode($match.Groups[1].Value);width=[int]$match.Groups[2].Value})} }
    $preferred=$candidates|Where-Object{$_.width -le $MaximumSourceWidth}|Sort-Object width -Descending|Select-Object -First 1
    if(-not $preferred){$preferred=$candidates|Sort-Object width|Select-Object -First 1}
    if($preferred){return $preferred.url}; return $source
}

# Download uncached media concurrently before rewriting HTML. The Internet
# Archive is used directly for McAfee CDN URLs because that CDN rejects hotlinks.
$remoteUrls = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($file in $articleFiles) {
    $html = Get-Content -Raw -LiteralPath $file
    foreach ($match in [regex]::Matches($html, '<img\b[^>]*>', 'IgnoreCase')) {
        $source = Get-Attribute $match.Value 'src'
        if (-not $source -or $source -notmatch '^https?://') { continue }
        $preferred = Select-BestSource $match.Value $source
        [void]$remoteUrls.Add($preferred)
        [void]$remoteUrls.Add($source)
    }
}

$prefetchItems = foreach ($url in $remoteUrls) {
    $hash = Get-UrlHash $url
    $existing = Get-ChildItem -LiteralPath $assetRoot -Filter "$hash.*" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $existing) { [pscustomobject]@{ url = $url; hash = $hash } }
}

if (-not $UseFallbackForUnavailable -and $prefetchItems.Count) {
    Write-Output "Prefetching $($prefetchItems.Count) uncached images with $PrefetchThrottle workers..."
    $prefetchResults = $prefetchItems | ForEach-Object -ThrottleLimit $PrefetchThrottle -Parallel {
        $item = $_; $assetRoot = $using:assetRoot
        try {
            $uri = [Uri]$item.url
            $extension = [IO.Path]::GetExtension($uri.AbsolutePath).ToLowerInvariant()
            if ($extension -eq '.jpeg') { $extension = '.jpg' }
            if ($extension -notin @('.jpg','.png','.gif','.webp','.svg','.avif')) { $extension = '.img' }
            $destination = Join-Path $assetRoot ($item.hash + $extension)
            $requestUrl = if ($uri.Host -match '(^|\.)mcafee\.com$') {
                'https://web.archive.org/web/20230000000000id_/' + $item.url
            } else { $item.url }
            $temporary = $destination + '.part-' + [Guid]::NewGuid().ToString('N')
            try {
                Invoke-WebRequest -Uri $requestUrl -OutFile $temporary -TimeoutSec 60 -MaximumRetryCount 2 -RetryIntervalSec 2 -Headers @{
                    'User-Agent' = 'Mozilla/5.0 HacksRelease-Static-Migrator/2.0'
                    'Referer' = 'https://hacksrelease.com/'
                }
                if ((Get-Item -LiteralPath $temporary).Length -lt 32) { throw 'Empty image response' }
                Move-Item -LiteralPath $temporary -Destination $destination -Force
                [pscustomobject]@{ url = $item.url; success = $true; error = $null }
            } finally {
                if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
            }
        } catch {
            [pscustomobject]@{ url = $item.url; success = $false; error = $_.Exception.Message }
        }
    }
    foreach ($result in $prefetchResults) {
        if (-not $result.success) {
            $downloadCache[$result.url] = $null
            $failures.Add([pscustomobject]@{ url = $result.url; error = $result.error })
        }
    }
    Write-Output "Prefetch complete: $(@($prefetchResults | Where-Object success).Count) downloaded, $(@($prefetchResults | Where-Object { -not $_.success }).Count) failed."
}

Write-Output "Scanning $($articleFiles.Count) article pages..."
$fileNumber = 0
foreach ($file in $articleFiles) {
    $fileNumber++; $html = Get-Content -Raw -LiteralPath $file
    $updated = [regex]::Replace($html, '<img\b[^>]*>', {
        param($match)
        $tag=$match.Value; $source=Get-Attribute $tag 'src'
        if(-not $source -or $source.StartsWith('../assets/') -or $source.StartsWith('data:') -or $source -notmatch '^https?://'){return $tag}
        $preferred=Select-BestSource $tag $source; $localPath=Save-RemoteImage $preferred
        if(-not $localPath -and $preferred -ne $source){$localPath=Save-RemoteImage $source}
        if(-not $localPath){$script:remoteRemaining++;return $tag}
        if($localPath -eq $fallbackWebPath){$script:fallbackTags++}
        $newTag=[regex]::Replace($tag,'\ssrc=["''][^"'']+["'']',' src="'+$localPath+'"','IgnoreCase')
        $newTag=[regex]::Replace($newTag,'\s(?:srcset|sizes)=["''][^"'']*["'']','','IgnoreCase')
        $newTag=[regex]::Replace($newTag,'\s(?:width|height)=["''][^"'']*["'']','','IgnoreCase')
        $isEmoji=try{([Uri]$source).Host -eq 's.w.org'}catch{$false}; $className=if($isEmoji){'article-emoji'}else{'localized-article-image'}
        if($newTag -match '\sclass=["'']([^"'']*)["'']'){$newTag=[regex]::Replace($newTag,'\sclass=["'']([^"'']*)["'']',{param($c)' class="'+$c.Groups[1].Value+' '+$className+'"'},'IgnoreCase')}else{$newTag=$newTag.Insert(4,' class="'+$className+'"')}
        if(-not $isEmoji -and $newTag -notmatch '\sloading='){$newTag=$newTag.Insert(4,' loading="lazy"')}
        if($newTag -notmatch '\sdecoding='){$newTag=$newTag.Insert(4,' decoding="async"')}
        $script:rewritten++; return $newTag
    }, 'IgnoreCase')
    if($updated -ne $html){Set-Content -Encoding utf8 -NoNewline -LiteralPath $file -Value $updated}
    if($fileNumber % 200 -eq 0){Write-Output "Processed $fileNumber of $($articleFiles.Count) pages..."}
}

$assetFiles=Get-ChildItem -LiteralPath $assetRoot -File
$report=[ordered]@{generatedAt=[DateTime]::UtcNow.ToString('o');articlePages=$articleFiles.Count;imageTagsRewritten=$rewritten;uniqueImagesDownloaded=$downloaded;cachedImagesReused=$reused;fallbackImageTags=$fallbackTags;remoteImagesRemaining=$remoteRemaining;localizedAssetFiles=$assetFiles.Count;localizedAssetBytes=($assetFiles|Measure-Object Length -Sum).Sum;failures=@($failures|Sort-Object url -Unique)}
$report|ConvertTo-Json -Depth 5|Set-Content -Encoding utf8 -LiteralPath $reportPath
$client.Dispose()
Write-Output "Localized $rewritten image tags into $($assetFiles.Count) files ($([math]::Round($report.localizedAssetBytes/1MB,1)) MB)."
Write-Output "Remote images remaining: $remoteRemaining. Unique download failures: $(@($report.failures).Count)."
