// Where the main window and the Explorer reach other parts of the GUI:
// the viewer, the shared audio pane, World mode and the updater.

import std;
import gui.game;
import gui.update_ui;
import gui.viewer.viewer;
import gui.viewer.thumbs;
import gui.viewer.tools;
import gui.audio.player;
import gui.pages.world;
namespace hooks;

// Open on one entry (a row of game::ix.entries), with nothing to step to.
// The Explorer and Favorites lists open theirs with their siblings.
fn open_entry(entry: i64) { viewer::open(entry); }

// Properties: the viewer showing `text`, titled with the archive's name.
fn show_text(title: const u8[:], info_line: const u8[:], text: const u8[:]) { viewer::show_text(title, info_line, text); }

// Opening an audio file stops the shared preview pane first (AudioPreview.Stop).
fn stop_preview() { audioplay::stop(); }

// Open in World: true when World mode took the entry (an interior or a
// map block); otherwise it has said why in the status line.
fn open_in_world(entry: i64) -> bool { worldview::open_in_world(entry) }

// View > Time of Day: "dawn", "day", "sunset" or "night"; "" when the
// current time matches none of them.
fn time_of_day() -> const u8[:] { worldview::time_preset() }
fn set_time_of_day(name: const u8[:]) { worldview::set_time_preset(name); }

// View > Show Water.
fn show_water() -> bool { worldview::show_water() }
fn toggle_water() { worldview::toggle_water(); }

// Tools > Setup RAD Video Tools (Bink)...: the viewer's RadVideoSetupDialog.
fn setup_rad_video() { viewer::open_rad_setup(); }

// Index > Cancel Indexing (CancelIndexCommand): finished archives stay cached.
fn cancel_indexing() { game::cancel_indexing(); }

// Tools > Clear Thumbnail Cache, with the C# status line.
fn clear_thumbnail_cache() { viewer::clear_thumbnail_cache_command(); }

// Settings > Check for Updates / Install Update.
fn check_menu_text() -> u8[>..] { str(update_ui::check_menu_text()) }
fn install_menu_text() -> u8[>..] { update_ui::install_menu_text() }
fn update_found() -> bool { update_ui::info.found }
fn check_for_updates() { update_ui::start_check(true); }
fn install_update() { update_ui::start_install(); }
