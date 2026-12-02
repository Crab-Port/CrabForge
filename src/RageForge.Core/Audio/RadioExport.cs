/* RAGEFORGE - Radio Metadata JSON Export */

using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace RageForge.Core.Audio;

public sealed record RadioCueSource(string Source, AwcMarkerTrack Track);

public sealed record RadioCueExportDocument(
    string Format,
    IReadOnlyList<RadioCueSource> Cues);

public sealed record RadioMetadataExportDocument(
    string Format,
    IReadOnlyList<RadioStationPools> Stations,
    IReadOnlyList<RadioStationSchedule> StationSchedules,
    IReadOnlyList<RadioNamedPool> UnassignedPools,
    IReadOnlyList<RadioNamedList> Lists,
    IReadOnlyList<RadioTrackCue> TrackCues,
    IReadOnlyList<RadioCueSource> Cues);

public static class RadioMetadataExporter
{
    public const string FormatVersion = "crabforge-radio-metadata-v1";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Converters = { new JsonStringEnumConverter() },
    };

    public static RadioMetadataExportDocument Build(
        RadioSchedule schedule,
        IReadOnlyList<RadioStationSchedule>? stationSchedules = null,
        IEnumerable<RadioTrackCue>? trackCues = null,
        IEnumerable<RadioCueSource>? cues = null) =>
        new(
            FormatVersion,
            schedule.StationPools,
            stationSchedules ?? [],
            schedule.UnassignedPools,
            schedule.Lists,
            trackCues?.ToList() ?? [],
            cues?.ToList() ?? []);

    public static RadioCueExportDocument BuildCues(IEnumerable<RadioCueSource> cues) =>
        new(FormatVersion, cues.ToList());

    public static string ToCueJson(RadioCueExportDocument document) =>
        JsonSerializer.Serialize(document, JsonOptions);

    public static void WriteCueJson(string path, RadioCueExportDocument document)
    {
        string? directory = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(directory))
            Directory.CreateDirectory(directory);
        File.WriteAllText(path, ToCueJson(document), new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
    }

    public static string ToJson(RadioMetadataExportDocument document) =>
        JsonSerializer.Serialize(document, JsonOptions);

    public static void WriteJson(string path, RadioMetadataExportDocument document)
    {
        string? directory = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(directory))
            Directory.CreateDirectory(directory);
        File.WriteAllText(path, ToJson(document), new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
    }

    public static void WriteJson(Stream stream, RadioMetadataExportDocument document)
    {
        using var writer = new StreamWriter(stream, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false), leaveOpen: true);
        writer.Write(ToJson(document));
    }
}
