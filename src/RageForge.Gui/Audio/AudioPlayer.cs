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
    private float _volume = 0.8f;
    private bool _muted;

    public event Action? Stopped;

    public bool IsPlaying => _out?.PlaybackState == PlaybackState.Playing;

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

    public void Play(DecodedAudio audio)
    {
        Stop();
        var bytes = MemoryMarshal.AsBytes(audio.Samples.AsSpan()).ToArray();
        _stream = new RawSourceWaveStream(new MemoryStream(bytes), new WaveFormat(audio.SampleRate, 16, audio.Channels));
        StartOutput();
    }

    public void PlayWavBytes(byte[] wavBytes, TimeSpan? startAt = null)
    {
        Stop();
        var reader = new WaveFileReader(new MemoryStream(wavBytes));
        if (startAt is { } pos && pos > TimeSpan.Zero && pos < reader.TotalTime)
            reader.CurrentTime = pos;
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
        _out = null;
        _volumeProvider = null;
        o?.Stop();
        o?.Dispose();
        _stream?.Dispose();
        _stream = null;
    }

    public void Dispose() => Stop();
}
