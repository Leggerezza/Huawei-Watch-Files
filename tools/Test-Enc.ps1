param(
  [Parameter(Mandatory = $true)][string]$WatchIp,
  [Parameter(Mandatory = $true)][int]$Port,
  [Parameter(Mandatory = $true)][string]$Code,
  [int]$BigBytes = 1048576,
  # Optional: upload a real file instead of random bytes, into a chosen folder.
  [string]$SourceFile = '',
  [string]$Dir = '/',
  [string]$Name = ''
)

$ErrorActionPreference = 'Stop'
$base = "http://${WatchIp}:$Port"
$jar = Join-Path $env:TEMP ("enc-" + [guid]::NewGuid().ToString('N') + ".txt")
# HttpClient rather than curl: PowerShell mangles large native output and the
# encrypted frames are much bigger than a typical command line response.
$script:http = [System.Net.Http.HttpClient]::new()
$script:http.Timeout = [TimeSpan]::FromSeconds(60)
$pass = 0; $fail = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
  if ($ok) { $script:pass++; "  PASS  $name" }
  else { $script:fail++; "  FAIL  $name  $detail" }
}

function HkdfSha256([byte[]]$ikm, [byte[]]$info, [int]$len) {
  $salt = New-Object byte[] 0
  $prk = [System.Security.Cryptography.HMACSHA256]::HashData($salt, $ikm)
  $okm = New-Object System.Collections.Generic.List[byte]
  $prev = New-Object byte[] 0
  $i = 1
  while ($okm.Count -lt $len) {
    $msg = New-Object System.Collections.Generic.List[byte]
    $msg.AddRange($prev); $msg.AddRange($info); $msg.Add([byte]$i)
    $prev = [System.Security.Cryptography.HMACSHA256]::HashData($prk, $msg.ToArray())
    $okm.AddRange($prev)
    $i++
  }
  return $okm.GetRange(0, $len).ToArray()
}

function Derive([string]$password, [byte[]]$salt) {
  $ms = [System.Security.Cryptography.Rfc2898DeriveBytes]::new($password, $salt, 150000,
    [System.Security.Cryptography.HashAlgorithmName]::SHA256)
  $master = $ms.GetBytes(32)
  return @{
    req = (HkdfSha256 $master ([Text.Encoding]::UTF8.GetBytes('watch-files/req/v2')) 32)
    res = (HkdfSha256 $master ([Text.Encoding]::UTF8.GetBytes('watch-files/res/v2')) 32)
  }
}

function Seal([byte[]]$key, [byte[]]$plain, [byte[]]$nonce = $null) {
  if (-not $nonce) { $nonce = New-Object byte[] 12; [System.Security.Cryptography.RandomNumberGenerator]::Fill($nonce) }
  $ct = New-Object byte[] $plain.Length
  $tag = New-Object byte[] 16
  $aes = [System.Security.Cryptography.AesGcm]::new($key)
  $aes.Encrypt($nonce, $plain, $ct, $tag); $aes.Dispose()
  return @{ nonce = $nonce; ct = $ct; tag = $tag; blob = ($ct + $tag) }
}

function Open([byte[]]$key, [byte[]]$blob, [byte[]]$nonce) {
  $ct = $blob[0..($blob.Length - 17)]
  $tag = $blob[($blob.Length - 16)..($blob.Length - 1)]
  $pt = New-Object byte[] $ct.Length
  $aes = [System.Security.Cryptography.AesGcm]::new($key)
  try { $aes.Decrypt($nonce, $ct, $tag, $pt) } finally { $aes.Dispose() }
  return $pt
}

function Frame([hashtable]$keys, [string]$sid, [int]$seq, [string]$json, [switch]$CorruptCt, [switch]$CorruptTag) {
  $s = Seal $keys.req ([Text.Encoding]::UTF8.GetBytes($json))
  $blob = $s.blob
  if ($CorruptCt) { $blob[0] = $blob[0] -bxor 0xFF }
  if ($CorruptTag) { $blob[$blob.Length - 1] = $blob[$blob.Length - 1] -bxor 0xFF }
  $body = @{ sid = $sid; seq = $seq; n = [Convert]::ToBase64String($s.nonce); ct = [Convert]::ToBase64String($blob) } | ConvertTo-Json -Compress
  # HttpClient instead of curl: capturing large native output through PowerShell
  # hits 'StandardOutputEncoding' and mangles the JSON.
  $content = [System.Net.Http.StringContent]::new($body, [Text.Encoding]::UTF8, 'application/json')
  $resp = $script:http.PostAsync("$base/enc/req", $content).GetAwaiter().GetResult()
  $payload = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
  return @{ status = [int]$resp.StatusCode; body = $payload }
}

function Unseal([hashtable]$keys, [string]$body) {
  $o = $body | ConvertFrom-Json
  $nonce = [Convert]::FromBase64String($o.n)
  $blob = [Convert]::FromBase64String($o.ct)
  return [Text.Encoding]::UTF8.GetString((Open $keys.res $blob $nonce))
}

function Hello() {
  $json = $script:http.GetStringAsync("$base/enc/hello").GetAwaiter().GetResult()
  return $json | ConvertFrom-Json
}

"=== 1. handshake ==="
# The encrypted mode deliberately does NOT log in over plaintext: the code is
# proven by the first authenticated frame.
$t0 = Get-Date
$h = Hello
$helloMs = [int]((Get-Date) - $t0).TotalMilliseconds
Check 'hello returns sid/salt/iter' ($h.sid.Length -gt 0 -and $h.salt.Length -gt 0 -and $h.iter -eq 150000) "sid=$($h.sid)"
"       key derivation on the watch took ${helloMs} ms"
$keys = Derive $Code ([Convert]::FromBase64String($h.salt))

"=== 2. authenticated round trip ==="
$r1 = Frame $keys $h.sid 1 '{"op":"ping"}'
Check 'ping status 200' ($r1.status -eq 200) "status=$($r1.status)"
Check 'ping decrypts to pong' ((Unseal $keys $r1.body) -match 'pong')
$r2 = Frame $keys $h.sid 2 '{"op":"list","p":"/"}'
$list = Unseal $keys $r2.body
Check 'list returns entries' ($list -match '"entries"') $list.Substring(0, [Math]::Min(80, $list.Length))

"=== 3. replay ==="
$replay = Frame $keys $h.sid 1 '{"op":"ping"}'
Check 'replayed sequence refused' ($replay.status -eq 400) "status=$($replay.status)"

"=== 4. tampering ==="
$badCt = Frame $keys $h.sid 3 '{"op":"ping"}' -CorruptCt
Check 'corrupted ciphertext refused' ($badCt.status -eq 400) "status=$($badCt.status)"
$badTag = Frame $keys $h.sid 4 '{"op":"ping"}' -CorruptTag
Check 'corrupted tag refused' ($badTag.status -eq 400) "status=$($badTag.status)"

"=== 5. wrong access code ==="
$h2 = Hello
$wrong = Derive '000000' ([Convert]::FromBase64String($h2.salt))
$bad = Frame $wrong $h2.sid 1 '{"op":"ping"}'
Check 'wrong code refused' ($bad.status -eq 400) "status=$($bad.status)"

"=== 6. chunked transfer of $BigBytes bytes ==="
$h3 = Hello
$keys3 = Derive $Code ([Convert]::FromBase64String($h3.salt))
$name = if ($Name) { $Name } elseif ($SourceFile) { [IO.Path]::GetFileName($SourceFile) } else { 'enc-big.bin' }
  if ($SourceFile) {
    $bytes = [IO.File]::ReadAllBytes($SourceFile)
    $BigBytes = $bytes.Length
  } else {
    $bytes = New-Object byte[] $BigBytes
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
  }
$chunk = 65536
$seq = 10
$off = 0
$err = ''
while ($off -lt $bytes.Length) {
  $len = [Math]::Min($chunk, $bytes.Length - $off)
  $slice = $bytes[$off..($off + $len - 1)]
  $last = ($off + $len -ge $bytes.Length)
  $cmd = @{ op = 'put'; p = $Dir; name = $name; off = $off; data = [Convert]::ToBase64String($slice); last = $last } | ConvertTo-Json -Compress
  $r = Frame $keys3 $h3.sid $seq $cmd
  $seq++
  if ($r.status -ne 200) { $err = "status=$($r.status) at off=$off"; break }
  $reply = Unseal $keys3 $r.body
  if ($reply -notmatch '"ok":true') { $err = "reply=$reply"; break }
  # A collision is resolved to (2), (3) ... server-side; the reply carries the
  # final name, which is what the download below must ask for.
  $parsed = $reply | ConvertFrom-Json
  if ($parsed.name) { $name = $parsed.name }
  $off += $len
}
Check 'chunked upload completed' ($err -eq '') $err

$down = New-Object System.Collections.Generic.List[byte]
$off = 0
$eof = $false
$err = ''
while (-not $eof) {
  $cmd = @{ op = 'get'; p = (($Dir -eq '/') ? '/' : "$Dir/") + $name; off = $off; len = 262144 } | ConvertTo-Json -Compress
  $r = Frame $keys3 $h3.sid $seq $cmd
  $seq++
  if ($r.status -ne 200) { $err = "status=$($r.status) at off=$off"; break }
  $reply = Unseal $keys3 $r.body | ConvertFrom-Json
  if (-not $reply.ok) { $err = $reply.error; break }
  $piece = [Convert]::FromBase64String($reply.data)
  $down.AddRange($piece)
  $off = $reply.off + $piece.Length
  $eof = [bool]$reply.eof
  if ($piece.Length -eq 0 -and -not $eof) { $err = 'stalled'; break }
}
Check 'chunked download completed' ($err -eq '') $err
$shaUp = (Get-FileHash -InputStream ([IO.MemoryStream]::new($bytes)) -Algorithm SHA256).Hash
$shaDown = (Get-FileHash -InputStream ([IO.MemoryStream]::new($down.ToArray())) -Algorithm SHA256).Hash
Check 'hash matches after round trip' ($shaUp -eq $shaDown) "up=$($shaUp.Substring(0,12)) down=$($shaDown.Substring(0,12))"

Remove-Item $jar -Force -ErrorAction SilentlyContinue
"================================================"
"  passed: $pass   failed: $fail"
if ($fail -gt 0) { exit 1 }






