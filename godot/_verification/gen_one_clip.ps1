
Add-Type -AssemblyName System.speech
$job = $args[0] | ConvertFrom-Json
$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
$fmt = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(22050, [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
$synth.SetOutputToWaveFile($job.path, $fmt)
try { $synth.SelectVoice($job.voice) } catch { Write-Host ("SELECT_ERR: " + $_.Exception.Message) }
$synth.Speak($job.text)
$synth.Dispose()
