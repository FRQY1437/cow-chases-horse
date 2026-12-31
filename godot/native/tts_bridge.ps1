# TTS bridge for 奶牛追马 (Cow Chases Horse).
#
# Godot 4.7's built-in DisplayServer TTS uses the WinRT Windows.Media.SpeechSynthesis
# API. On hosts where the OneCore voice pack is absent (verified on this machine:
# C:\Windows\Speech\OneCore\TTS\Voices does not exist) that API throws an
# unhandled winrt::hresult_error, which terminates the whole game process. This
# bridge uses the classic SAPI5 System.Speech API instead, which works with the
# desktop voices that are actually installed here.
#
# Protocol (line based, one command per line on stdin):
#   SAY<TAB>priority<TAB>text      queue an utterance
#   STOP                           cancel everything queued and speaking
#   PING                           reply PONG
#   QUIT                           exit
# Replies are written to stdout as: OK<TAB>cmd | ERR<TAB>reason | PONG
#
# Voices: -Voice selects a SAPI voice name. Rate -10..10.
#
# -ListVoices enumerates the installed SAPI voices, prints one "VOICE<TAB>name"
# line each, and exits. This is a SEPARATE short-lived process on purpose: voice
# enumeration must never be able to take down the long-lived speaking process, and
# a failure here has to be reportable as "no speech available" rather than as a
# silent no-op.

param(
    [string]$Voice = "",
    [string]$VoiceEncoded = "",
    [int]$Rate = 0,
    [int]$Volume = 100,
    [switch]$ListVoices
)

$ErrorActionPreference = "Stop"
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

try {
    Add-Type -AssemblyName System.Speech
    $synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
    # A piped/background child may have no default audio endpoint. Select voices
    # with an explicit null/file output; playback belongs to Godot's SFX bus.
    $synth.SetOutputToNull()
} catch {
    [Console]::Out.WriteLine("ERR`tinit`t" + $_.Exception.Message)
    exit 1
}

if ($ListVoices) {
    try {
        foreach ($v in $synth.GetInstalledVoices()) {
            if ($v.Enabled) {
                [Console]::Out.WriteLine("VOICE`t" + $v.VoiceInfo.Name)
            }
        }
    } catch {
        [Console]::Out.WriteLine("ERR`tlist`t" + $_.Exception.Message)
    }
    [Console]::Out.Flush()
    try { $synth.Dispose() } catch { }
    exit 0
}

if ($VoiceEncoded -ne "") {
    $Voice = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($VoiceEncoded))
}
if ($Voice -ne "") {
    try { $synth.SelectVoice($Voice) } catch {
        $names = @($synth.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name }) -join ";"
        [Console]::Out.WriteLine("ERR`tvoice`trequested=" + $Voice + "; installed=" + $names + "; " + $_.Exception.Message)
        [Console]::Out.Flush()
        $synth.Dispose()
        exit 1
    }
}
try {
    $synth.Rate = [Math]::Max(-10, [Math]::Min(10, $Rate))
    $synth.Volume = [Math]::Max(0, [Math]::Min(100, $Volume))
} catch { }

# Speak asynchronously so the loop keeps reading; SpeakAsync queues in order.
$synth.SpeakAsyncCancelAll()

[Console]::Out.WriteLine("OK`tready")
[Console]::Out.Flush()

while ($true) {
    $line = [Console]::In.ReadLine()
    if ($null -eq $line) { break }
    if ($line -eq "") { continue }

    $parts = $line.Split("`t")
    $cmd = $parts[0]

    switch ($cmd) {
        "SAY" {
            $text = if ($parts.Length -ge 3) { $parts[2] } else { "" }
            if ($text -eq "") {
                [Console]::Out.WriteLine("ERR`tsay`tempty")
            } else {
                try {
                    if ($parts.Length -lt 5) { throw "SAY requires utterance id and wave path" }
                    $synth.SetOutputToWaveFile($parts[4])
                    $synth.Speak($text)
                    $synth.SetOutputToNull()
                    [Console]::Out.WriteLine("SPOKEN`t" + $parts[3] + "`t" + $parts[4])
                } catch {
                    [Console]::Out.WriteLine("ERR`tsay`t" + $_.Exception.Message)
                }
            }
        }
        "STOP" {
            try {
                $synth.SpeakAsyncCancelAll()
                [Console]::Out.WriteLine("OK`tstop")
            } catch {
                [Console]::Out.WriteLine("ERR`tstop`t" + $_.Exception.Message)
            }
        }
        "CACHE" {
            # Render in the child, never synchronously on the game's frame thread.
            # CACHE<TAB>id<TAB>absolute wav path<TAB>text
            if ($parts.Length -ge 4) {
                $clip = $null
                try {
                    $clip = New-Object System.Speech.Synthesis.SpeechSynthesizer
                    # The active synth is authoritative. Windows process argument
                    # quoting can otherwise leave a requested multi-word name stale.
                    $clip.SetOutputToWaveFile($parts[2])
                    $clip.SelectVoice($Voice)
                    $clip.Rate = $synth.Rate
                    $clip.Speak($parts[3])
                    $clip.SetOutputToNull()
                    [Console]::Out.WriteLine("CLIP`t" + $parts[1] + "`t" + $parts[2])
                } catch {
                    [Console]::Out.WriteLine("ERR`tcache`t" + $_.Exception.Message)
                } finally {
                    if ($null -ne $clip) { $clip.Dispose() }
                }
            }
        }
        "VOLUME" {
            if ($parts.Length -ge 2) {
                $synth.Volume = [Math]::Max(0, [Math]::Min(100, [int]$parts[1]))
            }
        }
        "PING" {
            [Console]::Out.WriteLine("PONG")
        }
        "QUIT" {
            [Console]::Out.WriteLine("OK`tquit")
            [Console]::Out.Flush()
            break
        }
        default {
            [Console]::Out.WriteLine("ERR`tunknown`t" + $cmd)
        }
    }
    [Console]::Out.Flush()
}

try { $synth.SpeakAsyncCancelAll() } catch { }
try { $synth.Dispose() } catch { }
exit 0
