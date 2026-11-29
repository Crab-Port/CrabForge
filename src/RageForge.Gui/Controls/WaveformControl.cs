/* RAGEFORGE - Audio Waveform Control */

using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using RageForge.Core.Audio;

namespace RageForge.Gui.Controls;

public sealed class WaveformControl : Control
{
    private const int BinCount = 512;

    public static readonly StyledProperty<DecodedAudio?> AudioProperty =
        AvaloniaProperty.Register<WaveformControl, DecodedAudio?>(nameof(Audio));

    public static readonly StyledProperty<double> ProgressProperty =
        AvaloniaProperty.Register<WaveformControl, double>(nameof(Progress));

    private static readonly IBrush BgBrush = new SolidColorBrush(Color.Parse("#141418"));
    private static readonly IPen BorderPen = new Pen(new SolidColorBrush(Color.Parse("#333338")), 1);
    private static readonly IPen ZeroPen = new Pen(new SolidColorBrush(Color.Parse("#45FFFFFF")), 1);
    private static readonly IPen PeakUnplayedPen = new Pen(new SolidColorBrush(Color.Parse("#4B6399")), 1.2);
    private static readonly IPen RmsUnplayedPen = new Pen(new SolidColorBrush(Color.Parse("#6E86BC")), 1.2);
    private static readonly IPen PeakPlayedPen = new Pen(new SolidColorBrush(Color.Parse("#3B82F6")), 1.2);
    private static readonly IPen RmsPlayedPen = new Pen(new SolidColorBrush(Color.Parse("#93C5FD")), 1.2);
    private static readonly IPen PlayheadPen = new Pen(Brushes.White, 1.5);

    private readonly record struct Bin(float Min, float Max, float Rms);

    private Bin[]? _bins;
    private bool _scrubbing;

    static WaveformControl()
    {
        AffectsRender<WaveformControl>(ProgressProperty);
    }

    public WaveformControl()
    {
        ClipToBounds = true;
        Cursor = new Cursor(StandardCursorType.Hand);
    }

    public DecodedAudio? Audio
    {
        get => GetValue(AudioProperty);
        set => SetValue(AudioProperty, value);
    }

    public double Progress
    {
        get => GetValue(ProgressProperty);
        set => SetValue(ProgressProperty, value);
    }

    public event Action<double>? ScrubPreview;
    public event Action<double>? ScrubCommitted;

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == AudioProperty)
        {
            _bins = ComputeBins(change.GetNewValue<DecodedAudio?>());
            InvalidateVisual();
        }
    }

    private static Bin[]? ComputeBins(DecodedAudio? audio)
    {
        if (audio is null || audio.Samples.Length == 0 || audio.Channels <= 0)
            return null;

        int ch = audio.Channels;
        var samples = audio.Samples;
        int frames = samples.Length / ch;
        if (frames == 0) return null;

        int count = Math.Min(BinCount, frames);
        var bins = new Bin[count];
        double framesPerBin = (double)frames / count;

        for (int b = 0; b < count; b++)
        {
            int start = (int)(b * framesPerBin);
            int end = Math.Min(frames, Math.Max(start + 1, (int)((b + 1) * framesPerBin)));
            int step = Math.Max(1, (end - start) / 64);
            float min = 1f, max = -1f;
            double sumSq = 0;
            int n = 0;

            for (int f = start; f < end; f += step)
            {
                float mono = 0;
                int offset = f * ch;
                for (int c = 0; c < ch; c++)
                    mono += samples[offset + c];
                mono /= ch * 32768f;
                if (mono < min) min = mono;
                if (mono > max) max = mono;
                sumSq += mono * mono;
                n++;
            }

            float rms = n > 0 ? MathF.Sqrt((float)(sumSq / n)) : 0f;
            bins[b] = new Bin(Math.Clamp(min, -1f, 1f), Math.Clamp(max, -1f, 1f), Math.Clamp(rms, 0f, 1f));
        }

        return bins;
    }

    public override void Render(DrawingContext context)
    {
        double w = Bounds.Width;
        double h = Bounds.Height;
        if (w <= 2 || h <= 2) return;

        var rect = new Rect(0, 0, w, h);
        context.DrawRectangle(BgBrush, BorderPen, rect, 4, 4);

        double midY = h * 0.5;
        context.DrawLine(ZeroPen, new Point(1, midY), new Point(w - 1, midY));

        if (_bins is not { Length: > 0 } bins)
            return;

        double ampScale = (h - 6) * 0.5;
        double playX = Math.Clamp(Progress, 0, 1) * w;
        int stepCount = Math.Min(bins.Length, Math.Max(1, (int)w));

        for (int i = 0; i < stepCount; i++)
        {
            int bStart = (int)((long)i * bins.Length / stepCount);
            int bEnd = Math.Max(bStart + 1, (int)((long)(i + 1) * bins.Length / stepCount));
            float min = 1f, max = -1f, rms = 0f;
            for (int b = bStart; b < bEnd; b++)
            {
                var bin = bins[b];
                if (bin.Min < min) min = bin.Min;
                if (bin.Max > max) max = bin.Max;
                if (bin.Rms > rms) rms = bin.Rms;
            }

            double x = (i + 0.5) / stepCount * w;
            bool played = x <= playX && Progress > 0.001;

            double yTop = midY - max * ampScale;
            double yBot = midY - min * ampScale;
            if (yBot - yTop < 1.0)
            {
                yTop = midY - 0.5;
                yBot = midY + 0.5;
            }
            context.DrawLine(played ? PeakPlayedPen : PeakUnplayedPen, new Point(x, yTop), new Point(x, yBot));

            double rmsPx = rms * ampScale;
            if (rmsPx >= 1.0)
                context.DrawLine(played ? RmsPlayedPen : RmsUnplayedPen, new Point(x, midY - rmsPx), new Point(x, midY + rmsPx));
        }

        if (Progress > 0.001)
            context.DrawLine(PlayheadPen, new Point(playX, 2), new Point(playX, h - 2));
    }

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        if (_bins is null || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed || Bounds.Width <= 1) return;
        _scrubbing = true;
        e.Pointer.Capture(this);
        ScrubPreview?.Invoke(Math.Clamp(e.GetPosition(this).X / Bounds.Width, 0, 1));
        e.Handled = true;
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (!_scrubbing || Bounds.Width <= 1) return;
        ScrubPreview?.Invoke(Math.Clamp(e.GetPosition(this).X / Bounds.Width, 0, 1));
        e.Handled = true;
    }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        base.OnPointerReleased(e);
        if (!_scrubbing) return;
        _scrubbing = false;
        if (e.Pointer.Captured == this)
            e.Pointer.Capture(null);
        if (Bounds.Width > 1)
            ScrubCommitted?.Invoke(Math.Clamp(e.GetPosition(this).X / Bounds.Width, 0, 1));
        e.Handled = true;
    }
}
