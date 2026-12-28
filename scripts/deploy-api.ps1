param([Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
      [string]$Profile='zino-deploy')
$ErrorActionPreference='Stop'
$env:Path="C:\Program Files\Git\cmd;$env:Path"
$aws=(Get-Command aws.exe -ErrorAction SilentlyContinue).Source
if (!$aws) { $aws="$env:TEMP\opencode\zino-aws\unpack\Amazon\AWSCLIV2\aws.exe" }
$env:AWS_PAGER=''
$instance='i-06bcc23ab2bf37601'
$ip='16.4.64.9'
$target="ubuntu@$ip"
$options=@('--profile',$Profile,'--region','ap-south-1')
$address=& $aws ec2 describe-instances --instance-ids $instance --query 'Reservations[0].Instances[0].PublicIpAddress' --output text @options
if ($LASTEXITCODE -or $address -ne $ip) { throw 'Check AWS login and instance IP' }
$tmp=New-Item -Type Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString()))
Push-Location "$PSScriptRoot\.."
try {
  $dirty=git status --porcelain -- backend Dockerfile .dockerignore
  if ($LASTEXITCODE -or $dirty) { throw 'Commit backend changes before deploying' }
  $sha=git rev-parse HEAD
  if ($sha -notmatch '^[a-f0-9]{40}$') { throw 'Missing source commit' }
  $archive="$tmp\source.tar.gz"
  git archive --format=tar.gz "--output=$archive" HEAD -- backend Dockerfile .dockerignore
  if ($LASTEXITCODE) { throw 'Archive failed' }
  $hash=(Get-FileHash $archive).Hash.ToLower()
  $key="$tmp\session"
  ssh-keygen.exe -q -t ed25519 -f $key -N '""' -C zino-deploy
  if ($LASTEXITCODE) { throw 'Temporary key creation failed' }
  "$ip ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG3rQm/0WvZ0E3Pr4E9z+sbGaDm/IODz0fIB+OSTMmGA" | Set-Content "$tmp\hosts" -Encoding ascii
  $sshOptions=@('-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=yes','-o',"UserKnownHostsFile=$tmp\hosts",'-o','ConnectTimeout=15','-i',$key)
  $ok=& $aws ec2-instance-connect send-ssh-public-key --instance-id $instance --instance-os-user ubuntu --availability-zone ap-south-1a --ssh-public-key "file://$key.pub" --query Success --output text @options
  if ($LASTEXITCODE -or $ok -ne 'true') { throw 'EC2 Instance Connect failed' }
  scp.exe @sshOptions $archive "${target}:backend-$sha.tar.gz"
  if ($LASTEXITCODE) { throw 'Source transfer failed' }
  Get-Content -Raw scripts/deploy-api.sh | ssh.exe @sshOptions $target "tr -d '\r' | sudo bash -s -- $Version $sha $hash"
  if ($LASTEXITCODE) { throw 'Deployment failed; check the remote report' }
  $live=Invoke-RestMethod "https://$ip.sslip.io/version" -TimeoutSec 15
  if ($live.commit -ne $sha -or $live.version -ne $Version) { throw 'Unexpected public version' }
  $ready=Invoke-RestMethod "https://$ip.sslip.io/readyz" -TimeoutSec 15
  if ($ready.status -ne 'ready' -or $ready.database -ne 'ok' -or $ready.media -ne 'configured') { throw 'Readiness check failed' }
  $ready | Format-List status,database,media
  $live | Format-List name,version,commit
} finally {
  Pop-Location
  Remove-Item -Recurse -Force -LiteralPath $tmp.FullName
}
