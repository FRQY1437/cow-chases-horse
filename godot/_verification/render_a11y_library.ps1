param([Parameter(Mandatory=$true)][string]$JobsFile)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Speech
$jobs = Get-Content -LiteralPath $JobsFile -Raw -Encoding UTF8 | ConvertFrom-Json
$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
try {
    $currentVoice = ''
    foreach ($job in $jobs) {
        if (Test-Path -LiteralPath $job.path) { continue }
        if ($currentVoice -ne $job.voice) {
            $synth.SelectVoice($job.voice)
            $currentVoice = $job.voice
        }
        $synth.Rate = 0
        $synth.SetOutputToWaveFile($job.path)
        $synth.Speak($job.text)
        $synth.SetOutputToNull()
    }
} finally { $synth.Dispose() }
Write-Output ('SAPI_LIBRARY_RENDERED jobs=' + $jobs.Count)
