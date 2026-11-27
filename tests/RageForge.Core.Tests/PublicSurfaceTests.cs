/* RAGEFORGE - Public Surface Tests */

using System.Reflection;
using RageForge.Core.Carve;

namespace RageForge.Core.Tests;

public class PublicSurfaceTests
{
    private static readonly string[] RemovedMethods = ["ExtractRaw", "WriteGlb", "WriteScene", "WriteWav", "ExportArea", "ExportTexture", "SafeName"];

    private static IEnumerable<Type> PublicTypes => typeof(Rpf9Carver).Assembly.GetExportedTypes();

    [Fact]
    public void Core_has_no_export_types()
    {
        Assert.DoesNotContain(PublicTypes, t => t.Name.Contains("Export", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(PublicTypes, t => t.Namespace == "RageForge.Core.Exporters");
        Assert.DoesNotContain(PublicTypes, t => t.FullName == "RageForge.Core.Imaging.Png");
    }

    [Fact]
    public void Core_has_no_export_methods()
    {
        var methods = PublicTypes.SelectMany(t => t.GetMethods(BindingFlags.Public | BindingFlags.Static | BindingFlags.Instance | BindingFlags.DeclaredOnly));
        Assert.DoesNotContain(methods, m => m.Name.StartsWith("Export", StringComparison.Ordinal) || RemovedMethods.Contains(m.Name));
    }

    [Fact]
    public void Core_has_no_cryptography_dependency()
    {
        var referenced = typeof(Rpf9Carver).Assembly.GetReferencedAssemblies().Select(a => a.Name);
        Assert.DoesNotContain(referenced, n => n is not null && n.Contains("Cryptography", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(PublicTypes, t => t.Name.Contains("Cipher", StringComparison.OrdinalIgnoreCase) || t.Name.Contains("Decrypt", StringComparison.OrdinalIgnoreCase));
    }
}
