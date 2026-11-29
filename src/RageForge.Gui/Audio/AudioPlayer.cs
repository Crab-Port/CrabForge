/* RAGEFORGE - Audio Player */

using System.IO;
using System.Runtime.InteropServices;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using RageForge.Core.Audio;

namespace RageForge.Gui.Audio;

public sealed class AudioPlayer : IDisposable
{
    private WaveOutEvent? _out;
    private WaveStream? _stream;
    private VolumeSampleProvider? _volumeProvider;
    private TimeSpan _startOffset;
    private float _volume = 0.8f;
    private bool _muted;

    public event Action? Stopped;

    public bool IsPlaying => _out?.PlaybackState == PlaybackState.Playing;

    public double? PlaybackPositionSeconds
    {
        get
        {
            var o = _out;
            if (o is null || o.PlaybackState != PlaybackState.Playing) return null;
            try
            {
                long bytes = o.GetPosition();
                int bps = o.OutputWaveFormat.AverageBytesPerSecond;
                if (bps <= 0) return null;
                return _startOffset.TotalSeconds + (double)bytes / bps;
            }
            catch
            {
                return null;
            }
        }
    }

    public TimeSpan Position
    {
        get
        {
            var s = _stream;
            if (s is null) return TimeSpan.Zero;
            try { return s.CurrentTime; }
            catch { return TimeSpan.Zero; }
        }
    }

    public TimeSpan Duration
    {
        get
        {
            var s = _stream;
            if (s is null) return TimeSpan.Zero;
            try { return s.TotalTime; }
            catch { return TimeSpan.Zero; }
        }
    }

    public float Volume
    {
        get => _volume;
        set
        {
            _volume = Math.Clamp(value, 0f, 1f);
            if (_volumeProvider is not null)
                _volumeProvider.Volume = _muted ? 0f : _volume;
        }
    }

    public bool IsMuted
    {
        get => _muted;
        set
        {
            _muted = value;
            if (_volumeProvider is not null)
                _volumeProvider.Volume = _muted ? 0f : _volume;
        }
    }

    public void Play(DecodedAudio audio, TimeSpan? startAt = null)
    {
        Stop();
        var bytes = MemoryMarshal.AsBytes(audio.Samples.AsSpan()).ToArray();
        var fmt = new WaveFormat(audio.SampleRate, 16, audio.Channels);
        var stream = new RawSourceWaveStream(new MemoryStream(bytes), fmt);
        _startOffset = TimeSpan.Zero;
        if (startAt is { } pos && pos > TimeSpan.Zero && stream.Length > fmt.BlockAlign)
        {
            long bytePos = (long)(pos.TotalSeconds * fmt.AverageBytesPerSecond);
            bytePos -= bytePos % fmt.BlockAlign;
            stream.Position = Math.Clamp(bytePos, 0, stream.Length - fmt.BlockAlign);
            _startOffset = stream.CurrentTime;
        }
        _stream = stream;
        StartOutput();
    }

    public void PlayWavBytes(byte[] wavBytes, TimeSpan? startAt = null)
    {
        Stop();
        var reader = new WaveFileReader(new MemoryStream(wavBytes));
        _startOffset = TimeSpan.Zero;
        if (startAt is { } pos && pos > TimeSpan.Zero && pos < reader.TotalTime)
        {
            reader.CurrentTime = pos;
            _startOffset = reader.CurrentTime;
        }
        _stream = reader;
        StartOutput();
    }

    private void StartOutput()
    {
        if (_stream is null) return;
        _volumeProvider = new VolumeSampleProvider(_stream.ToSampleProvider())
        {
            Volume = _muted ? 0f : _volume,
        };
        var output = new WaveOutEvent { DesiredLatency = 100 };
        output.PlaybackStopped += (sender, _) =>
        {
            if (ReferenceEquals(sender, _out))
                Stopped?.Invoke();
        };
        output.Init(_volumeProvider);
        _out = output;
        output.Play();
    }

    public void Stop()
    {
        var o = _out;
        var s = _stream;
        _out = null;
        _volumeProvider = null;
        _stream = null;
        if (o is null && s is null)
            return;

        // Dispose WinMM WaveOutEvent off the UI thread so rapid archive switching
        // never blocks or deadlocks the UI thread inside waveOutReset/waveOutClose.
        _ = Task.Run(() =>
        {
            try { o?.Stop(); } catch { }
            try { o?.Dispose(); } catch { }
            try { s?.Dispose(); } catch { }
        });
    }

    public void Dispose() => Stop();
}
