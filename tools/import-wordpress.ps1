param(
    [string]$SiteUrl = 'https://hacksrelease.com',
    [switch]$SkipMedia
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$apiRoot = "$($SiteUrl.TrimEnd('/'))/wp-json/wp/v2"
$headers = @{ 'User-Agent' = 'HacksRelease-Static-Migrator/1.0' }

function Encode([string]$value) { [Net.WebUtility]::HtmlEncode([Net.WebUtility]::HtmlDecode($value)) }
function PlainText([string]$value) {
    $withoutTags = $value -replace '(?is)<style\b.*?</style>', '' -replace '(?is)<script\b.*?</script>', '' -replace '(?s)<[^>]+>', ' '
    return ([Net.WebUtility]::HtmlDecode($withoutTags) -replace '\s+', ' ').Trim()
}
function SafeContent([string]$value) {
    return $value -replace '(?is)<script\b.*?</script>', '' -replace '(?is)<iframe\b[^>]*>.*?</iframe>', '' -replace '(?is)<form\b[^>]*>.*?</form>', '' -replace '\son\w+\s*=\s*(["'']).*?\1', ''
}

Write-Output 'Reading WordPress site metadata...'
$siteInfo = Invoke-RestMethod -Headers $headers -Uri "$($SiteUrl.TrimEnd('/'))/wp-json"
$firstResponse = Invoke-WebRequest -UseBasicParsing -Headers $headers -Uri "$apiRoot/posts?per_page=100&page=1&_embed=1"
$totalPages = [int]$firstResponse.Headers['X-WP-TotalPages'][0]
$totalPosts = [int]$firstResponse.Headers['X-WP-Total'][0]
$posts = @($firstResponse.Content | ConvertFrom-Json)
Write-Output "Found $totalPosts published posts across $totalPages API pages."

for ($page = 2; $page -le $totalPages; $page++) {
    Write-Output "Fetching post batch $page of $totalPages..."
    $batch = Invoke-RestMethod -Headers $headers -Uri "$apiRoot/posts?per_page=100&page=$page&_embed=1"
    $posts += @($batch)
}

$mediaUrls = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$mediaPattern = 'https?://(?:www\.)?hacksrelease\.com/wp-content/uploads/[^\s"''<>\)]+ '
$mediaPattern = $mediaPattern.Trim()
foreach ($post in $posts) {
    foreach ($match in [regex]::Matches($post.content.rendered, $mediaPattern, 'IgnoreCase')) {
        [void]$mediaUrls.Add(($match.Value -replace '&amp;', '&'))
    }
    if ($post._embedded.'wp:featuredmedia' -and $post._embedded.'wp:featuredmedia'[0].source_url) {
        [void]$mediaUrls.Add([string]$post._embedded.'wp:featuredmedia'[0].source_url)
    }
}

$mediaMap = @{}
$mediaRoot = Join-Path $projectRoot 'assets\uploads'
New-Item -ItemType Directory -Force -Path $mediaRoot | Out-Null
if (-not $SkipMedia) {
    $mediaNumber = 0
    foreach ($url in $mediaUrls) {
        $mediaNumber++
        try {
            $uri = [Uri]$url
            $marker = '/wp-content/uploads/'
            $position = $uri.AbsolutePath.IndexOf($marker, [StringComparison]::OrdinalIgnoreCase)
            if ($position -lt 0) { continue }
            $relative = [Uri]::UnescapeDataString($uri.AbsolutePath.Substring($position + $marker.Length)).Replace('/', [IO.Path]::DirectorySeparatorChar)
            if ($relative.Contains('..')) { continue }
            $target = Join-Path $mediaRoot $relative
            $parent = Split-Path -Parent $target
            New-Item -ItemType Directory -Force -Path $parent | Out-Null
            if (-not (Test-Path -LiteralPath $target)) {
                if ($mediaNumber % 50 -eq 0) { Write-Output "Downloading media $mediaNumber of $($mediaUrls.Count)..." }
                Invoke-WebRequest -UseBasicParsing -Headers $headers -Uri $url -OutFile $target
            }
            $webPath = '/assets/uploads/' + ($relative.Replace([IO.Path]::DirectorySeparatorChar, '/'))
            $mediaMap[$url] = $webPath
            $mediaMap[$uri.GetLeftPart([UriPartial]::Path)] = $webPath
        } catch {
            Write-Warning "Could not download $url"
        }
    }
}

function LocalizeMedia([string]$html) {
    return [regex]::Replace($html, $mediaPattern, {
        param($match)
        $url = $match.Value -replace '&amp;', '&'
        if ($mediaMap.ContainsKey($url)) { return $mediaMap[$url] }
        try {
            $clean = ([Uri]$url).GetLeftPart([UriPartial]::Path)
            if ($mediaMap.ContainsKey($clean)) { return $mediaMap[$clean] }
        } catch {}
        return $match.Value
    }, 'IgnoreCase')
}

$postRecords = [Collections.Generic.List[object]]::new()
$postLookup = @{}
foreach ($post in $posts) {
    $categories = @()
    if ($post._embedded.'wp:term') {
        $categories = @($post._embedded.'wp:term'[0] | ForEach-Object { [pscustomobject]@{ name = [Net.WebUtility]::HtmlDecode($_.name); slug = $_.slug } })
    }
    $title = [Net.WebUtility]::HtmlDecode($post.title.rendered)
    $excerpt = PlainText $post.excerpt.rendered
    if (-not $excerpt) { $excerpt = (PlainText $post.content.rendered) }
    if ($excerpt.Length -gt 220) { $excerpt = $excerpt.Substring(0, 217).TrimEnd() + '...' }
    $featured = $null
    if ($post._embedded.'wp:featuredmedia') { $featured = [string]$post._embedded.'wp:featuredmedia'[0].source_url }
    if (-not $featured) {
        $firstImage = [regex]::Match($post.content.rendered, 'https?://(?:www\.)?hacksrelease\.com/wp-content/uploads/[^\s"''<>\)]+', 'IgnoreCase')
        if ($firstImage.Success) { $featured = $firstImage.Value -replace '&amp;', '&' }
    }
    if ($featured -and $mediaMap.ContainsKey($featured)) { $featured = $mediaMap[$featured] }
    $record = [pscustomobject]@{
        id = $post.id
        slug = $post.slug
        title = $title
        excerpt = $excerpt
        date = ([DateTime]$post.date).ToString('yyyy-MM-ddTHH:mm:ss')
        displayDate = ([DateTime]$post.date).ToString('MMM dd, yyyy')
        author = if ($post._embedded.author) { $post._embedded.author[0].name } else { 'HacksRelease' }
        categories = $categories
        featuredImage = $featured
        url = "/$($post.slug)/"
    }
    $postRecords.Add($record)
    $postLookup[$post.id] = $post
}

$dataFolder = Join-Path $projectRoot 'data'
New-Item -ItemType Directory -Force -Path $dataFolder | Out-Null
$postRecords | ConvertTo-Json -Depth 6 -Compress | Set-Content -Encoding utf8 (Join-Path $dataFolder 'posts.json')

Write-Output 'Generating static article pages...'
for ($index = 0; $index -lt $postRecords.Count; $index++) {
    $record = $postRecords[$index]
    $post = $postLookup[$record.id]
    $content = LocalizeMedia (SafeContent $post.content.rendered)
    $categoryLinks = ($record.categories | ForEach-Object { '<a href="../?category=' + (Encode $_.slug) + '">' + (Encode $_.name) + '</a>' }) -join ' · '
    if (-not $categoryLinks) { $categoryLinks = '<a href="../">Cybersecurity</a>' }
    $featuredMarkup = if ($record.featuredImage) { '<img class="article-hero-image" src="' + (Encode $(if ($record.featuredImage.StartsWith('/')) { '..' + $record.featuredImage } else { $record.featuredImage })) + '" alt="" fetchpriority="high">' } else { '' }
    $previous = if ($index -lt $postRecords.Count - 1) { $postRecords[$index + 1] } else { $null }
    $next = if ($index -gt 0) { $postRecords[$index - 1] } else { $null }
    $previousMarkup = if ($previous) { '<a href="../' + (Encode $previous.slug) + '/"><span>Previous</span><strong>' + (Encode $previous.title) + '</strong></a>' } else { '<span></span>' }
    $nextMarkup = if ($next) { '<a class="next" href="../' + (Encode $next.slug) + '/"><span>Next</span><strong>' + (Encode $next.title) + '</strong></a>' } else { '<span></span>' }
    $description = Encode $record.excerpt
    $titleEncoded = Encode $record.title
    $page = @"
<!doctype html>
<html lang="en" data-theme="dark">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="description" content="$description">
  <meta name="author" content="$(Encode $record.author)">
  <meta property="og:type" content="article">
  <meta property="og:title" content="$titleEncoded">
  <meta property="og:description" content="$description">
  <meta property="og:url" content="$SiteUrl/$($record.slug)/">
  $(if ($record.featuredImage) { '<meta property="og:image" content="' + (Encode $(if ($record.featuredImage.StartsWith('/')) { $SiteUrl + $record.featuredImage } else { $record.featuredImage })) + '">' })
  <link rel="canonical" href="$SiteUrl/$($record.slug)/">
  <link rel="stylesheet" href="../styles.css">
  <link rel="stylesheet" href="../article.css">
  <script defer src="../article.js"></script>
  <title>$titleEncoded — HacksRelease</title>
</head>
<body class="article-page">
  <a class="skip-link" href="#article">Skip to article</a>
  <div class="reading-progress" id="readingProgress" aria-hidden="true"></div>
  <header class="site-header article-header"><div class="shell nav-wrap">
    <a class="brand" href="../" aria-label="HacksRelease home"><span class="brand-mark" aria-hidden="true"><i></i><i></i><i></i></span><span>HACKS<span>RELEASE</span></span></a>
    <nav class="nav" id="primaryNav" aria-label="Primary navigation"><a href="../#latest">Latest</a><a href="../?category=cyber-security#latest">Cyber Security</a><a href="../?category=hacking-news#latest">Hacking News</a><a href="../#newsletter">Briefing</a></nav>
    <div class="nav-actions"><button class="icon-button" id="themeToggle" type="button" aria-label="Switch theme"><svg class="moon" viewBox="0 0 24 24" aria-hidden="true"><path d="M20.2 15.1A8.5 8.5 0 0 1 8.9 3.8a8.5 8.5 0 1 0 11.3 11.3Z"/></svg><svg class="sun" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="3.5"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg></button><button class="menu-button" id="menuButton" type="button" aria-expanded="false" aria-controls="primaryNav"><span></span><span></span></button></div>
  </div></header>
  <main id="article">
    <header class="article-masthead shell"><div class="article-taxonomy">$categoryLinks</div><h1>$titleEncoded</h1><p class="article-deck">$description</p><div class="article-byline"><strong>$(Encode $record.author)</strong><span>$(Encode $record.displayDate)</span><span id="readTime"></span></div></header>
    $featuredMarkup
    <article class="article-content shell">$content</article>
    <nav class="article-pagination shell" aria-label="More articles">$previousMarkup$nextMarkup</nav>
    <section class="article-cta"><div class="shell"><span class="kicker">Continue exploring</span><h2>More signal. Less noise.</h2><a class="button button-primary" href="../#latest">Browse all research →</a></div></section>
  </main>
  <footer><div class="shell footer-bottom"><span>© 2026 HacksRelease. Discover Cybersecurity.</span><span><a href="../">Home</a><a href="../sitemap.xml">Sitemap</a></span></div></footer>
</body></html>
"@
    $postFolder = Join-Path $projectRoot $record.slug
    New-Item -ItemType Directory -Force -Path $postFolder | Out-Null
    Set-Content -Encoding utf8 -LiteralPath (Join-Path $postFolder 'index.html') -Value $page
    if (($index + 1) % 100 -eq 0) { Write-Output "Generated $($index + 1) of $totalPosts pages..." }
}

$sitemapEntries = $postRecords | ForEach-Object { "  <url><loc>$SiteUrl/$($_.slug)/</loc><lastmod>$($_.date.Substring(0,10))</lastmod></url>" }
$sitemap = @("<?xml version=`"1.0`" encoding=`"UTF-8`"?>", '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">', "  <url><loc>$SiteUrl/</loc></url>") + $sitemapEntries + '</urlset>'
Set-Content -Encoding utf8 (Join-Path $projectRoot 'sitemap.xml') -Value $sitemap

$latestRss = $postRecords | Select-Object -First 50 | ForEach-Object { '<item><title>' + (Encode $_.title) + '</title><link>' + $SiteUrl + '/' + $_.slug + '/</link><guid>' + $SiteUrl + '/' + $_.slug + '/</guid><pubDate>' + ([DateTime]$_.date).ToUniversalTime().ToString('r') + '</pubDate><description>' + (Encode $_.excerpt) + '</description></item>' }
$rss = '<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>HacksRelease</title><link>' + $SiteUrl + '</link><description>Discover Cybersecurity</description>' + ($latestRss -join '') + '</channel></rss>'
Set-Content -Encoding utf8 (Join-Path $projectRoot 'feed.xml') -Value $rss

Write-Output "Migration complete: $totalPosts pages, $($mediaMap.Count) localized media URL mappings."
