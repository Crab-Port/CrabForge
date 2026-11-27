/* RAGEFORGE - Map Grid Tests */

using System.Numerics;
using RageForge.Core.World;

namespace RageForge.Core.Tests;

public class MapGridTests
{
    private static MapGrid<Vector4> Grid(params Vector4[] blocks) => new(blocks, b => b, 200f);

    [Fact]
    public void Block_is_listed_in_every_cell_it_overlaps()
    {
        var grid = Grid(new Vector4(190, 50, 0, 20));

        Assert.Single(grid.ItemsOf(new GridCell(0, 0)));
        Assert.Single(grid.ItemsOf(new GridCell(1, 0)));
        Assert.Empty(grid.ItemsOf(new GridCell(2, 0)));
    }

    [Fact]
    public void Cells_within_radius_come_nearest_first()
    {
        var grid = Grid(new Vector4(100, 100, 0, 10), new Vector4(500, 100, 0, 10), new Vector4(2500, 100, 0, 10));

        var cells = grid.CellsWithin(new Vector2(450, 100), 300);

        Assert.Equal([new GridCell(2, 0), new GridCell(0, 0)], cells);
    }

    [Fact]
    public void Negative_coordinates_map_to_negative_cells()
    {
        var grid = Grid();

        Assert.Equal(new GridCell(-1, -2), grid.CellOf(new Vector2(-0.5f, -201f)));
        Assert.True(grid.Contains(new GridCell(-1, 0), new Vector3(-10, 10, 0)));
    }

    [Fact]
    public void Non_finite_bounds_are_ignored()
    {
        var grid = Grid(new Vector4(float.NaN, 0, 0, 10));

        Assert.Equal(0, grid.Count);
    }
}
