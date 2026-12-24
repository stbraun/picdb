// Text of the Help window (Help > PicDB Help, ⌘?). Inline Markdown per
// paragraph. Keep it in step with the app: menus in Commands.swift, the
// picture list's context menu in PictureList.swift.

import Foundation

enum HelpTopic: String, CaseIterable, Identifiable, Hashable {
    case gettingStarted, findingPictures, editingPictures, persons, files, importing,
         tagsAndGroups, shortcuts, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gettingStarted: "Getting Started"
        case .findingPictures: "Finding Pictures"
        case .editingPictures: "Tagging and Grouping"
        case .persons: "Finding Persons"
        case .files: "Working with Files"
        case .importing: "Importing Pictures"
        case .tagsAndGroups: "Managing Tags and Groups"
        case .shortcuts: "Keyboard Shortcuts"
        case .settings: "Settings & Troubleshooting"
        }
    }

    var symbol: String {
        switch self {
        case .gettingStarted: "star"
        case .findingPictures: "magnifyingglass"
        case .editingPictures: "tag"
        case .persons: "person.crop.rectangle"
        case .files: "doc"
        case .importing: "square.and.arrow.down.on.square"
        case .tagsAndGroups: "list.bullet.indent"
        case .shortcuts: "keyboard"
        case .settings: "gearshape"
        }
    }

    var sections: [HelpSection] {
        switch self {
        case .gettingStarted: [
            HelpSection(nil, [
                "PicDB keeps a catalog of your pictures and videos in a PostgreSQL database. The files stay where they are; PicDB stores their paths, a description, a hash of the content, and the **tags** and **groups** you assign.",
                "**Tags** describe what a picture shows (*nature › landscape*). **Groups** collect pictures that belong together (*vacation › europe_trip*). Both form hierarchies: an entry can have entries below it.",
            ]),
            HelpSection("First steps", [
                "1. Choose **PicDB › Settings…** (⌘,) and enter the database connection. **Test Connection** checks it, **Save and Reconnect** uses it.",
                "2. Create a few tags in the **Tags** tab and groups in the **Groups** tab.",
                "3. In the **Pictures** tab, choose **Import New Pictures…** (⌘I) to register the files of a folder.",
                "4. Select pictures in the list and assign tags and groups in the editor on the right.",
            ]),
            HelpSection("The window", [
                "**Pictures** (⌘1): filter on the left, list in the middle, editor and preview on the right.",
                "**Groups** (⌘2) and **Tags** (⌘3): the hierarchy on the left, the selected entry on the right.",
                "**Persons** (⌘4): the identified persons on the left, details and pictures of the selected one on the right.",
                "Every tag and group outline folds: click a triangle (or press → and ←) to unfold or fold one entry, ⌥-click it for the entry and everything below. The button next to the search field or heading unfolds the whole outline, or folds it while anything is unfolded. Search matches, assigned entries (with **Assigned only**) and the selected entry are unfolded automatically.",
                "The number at the end of a row counts the pictures of the tag or group, including those of the entries below it. It is updated after saving, importing and deleting pictures.",
                "The status bar shows the database in use and how many pictures, groups and tags it holds.",
            ]),
        ]
        case .findingPictures: [
            HelpSection("Filter", [
                "**Path** and **Description** are SQL LIKE patterns: `%` matches any text, `_` a single character. `%/2024/%` finds every path containing */2024/*. A picture without a description counts as having an empty one.",
                "**Content** finds pictures by what they show. Describe it in English, for example *beach at sunset* or *two dogs on a sofa*. The best matches come first. The other criteria apply, too, so a path, tag or group narrows the search.",
                "Each picture is analyzed once, on this Mac only; the first search of many pictures can take long. **Cancel** (Esc) keeps what was done. Turn off **Analyze new pictures first** to search only pictures analyzed before. Videos and web addresses are left out. Two things are needed once: `scripts/migrate_picture_content.sql` and `make content-models` (see the README).",
                "**Text** finds pictures by the text in them, such as signs, labels or screenshots: every word you type must occur, in any case (*exit berlin*). PicDB recognizes the text on this Mac when pictures are imported, with **Recalculate Hash**, when **Modified Files** finds a changed file, and when you select a picture whose text is not known yet; `picdb-tool recognize-text` analyzes the pictures registered earlier. Videos have no text.",
                "**Show Pictures** and **Videos** choose the kind of file; both are on by default. Videos are MP4, MPEG and QuickTime files, everything else counts as a picture.",
                "**Max. records** limits how many pictures are loaded.",
                "Click a tag or group in the filter to cycle it: **required** (the picture must have it) → **excluded** (pictures with it, or with an entry below it, are left out) → not used. The heading shows how many are required and excluded.",
                "**Load Pictures** (⌘L, or Return in a filter field) shows the matching pictures and moves the keyboard focus to the list, selecting the first picture if none is selected. **Reset** (⌘R) restores the default filter and empties the list. **Edit Filter** (⌘F) jumps to the Path field.",
            ]),
            HelpSection("Find", [
                "The **Find** menu in the toolbar and the **Pictures** menu offer searches over the whole database:",
                "• **Missing Files** (⇧⌘M): pictures whose file no longer exists.",
                "• **Modified Files** (⇧⌘H): pictures whose file no longer matches its stored hash, for example after editing it. Every file is read, so this takes a while. Pictures without a hash and missing files are not listed. The file and picture sizes of the listed pictures are updated at once; **Recalculate Hash** accepts the new contents.",
                "• **Duplicates** (⇧⌘D): pictures with the same content hash.",
                "• **Pictures Without Tags** (⇧⌘U): up to Max. records untagged pictures.",
                "A progress bar shows while a search runs; **Cancel** (Esc) stops it and keeps the previous list. When a search finds nothing, a message says so.",
            ]),
            HelpSection("The list", [
                "The list shows the pictures as a **table** or as **thumbnails**: switch with the buttons above the list or with **View › Pictures as Table** (⌥⌘1) and **Pictures as Thumbnails** (⌥⌘2). The slider next to the buttons sets the thumbnail size.",
                "**Go to Picture List** (⌥⌘F) moves the keyboard focus to the list; without a selection it selects the first picture (the top-left thumbnail).",
                "**Home** and **End** (or ⌥↑ and ⌥↓; fn← and fn→ on laptops) jump to the first and last picture; with ⇧ they extend the selection to there. **Page Down** and **Page Up** (or ⌃F and ⌃B; fn↓ and fn↑ on laptops) scroll one page; the selection moves along and keeps its place on screen.",
                "In the table, a person icon in the first column marks pictures with identified persons. While the pictures of one person are listed, the icon is colored where this person is identified. An orange question mark on the icon means further faces in the picture are not named yet; faces marked as not relevant do not count. Point at the icon to see the names; click the column header to bring these pictures to the top.",
                "The **Tags** column shows how many tags a picture has, the parent tags that come with an assigned tag included. Sort by it to find pictures with few or no tags.",
                "Click a column header to sort; the thumbnails use the same order. Select several pictures with ⌘-click or ⇧-click, or drag a frame around thumbnails. Selection, context menu, Quick Look and keys work the same in both views.",
                "A thumbnail with a warning sign belongs to a missing file; a globe marks a web address.",
            ]),
        ]
        case .editingPictures: [
            HelpSection("One picture", [
                "Select a picture to edit its **identifier**, **path** and **description**, and its tags and groups. The description can have several lines (two are visible, more scroll): Return starts a new one, ⌘S saves. The preview below shows images and videos (MPEG files cannot be previewed).",
                "**Size** shows the file size and the picture size in pixels, as displayed (rotation applied). PicDB measures them on import, with **Recalculate Hash**, and when **Modified Files** finds a changed file. For pictures registered earlier it shows a dash until `picdb-tool measure-all` has run.",
                "**Text** shows the text recognized in the picture; pictures without text have no Text row. Selecting a picture whose text is not known yet recognizes it. Click the text to see all of it and to correct recognition errors: **Save** (⌘Return) stores your text at once, marked with a pencil. Corrected text stays until the file changes; **Recognize Again** replaces it with a new recognition.",
                "**Hash** is shortened in the middle when the editor is too narrow; click it to see the whole hash and copy it.",
                "**Persons** lists the people identified in the picture, if there are any; point at them to see aliases and descriptions. Use **Find Person…** (⇧⌘P) to change them.",
            ]),
            HelpSection("Several pictures", [
                "With several pictures selected, the editor changes tags and groups for all of them at once. A dash marks an entry that only some of them have; click it to assign it to all, click again to remove it from all.",
            ]),
            HelpSection("Hierarchies", [
                "Assigning a tag or group also assigns all entries above it: tagging *landscape* tags the picture with *nature*, too. Removing an entry also removes the entries below it.",
                "**Assigned only** shows just the assigned entries and their parents; turn it off to see the whole hierarchy. The search field narrows the list.",
            ]),
            HelpSection("Saving", [
                "**Save** (⌘S) writes the changes; **Revert** discards them. Selecting other pictures also discards unsaved changes.",
            ]),
        ]
        case .persons: [
            HelpSection("Find a person", [
                "1. Control-click a picture and choose **Find Person…**, or select it and press ⇧⌘P.",
                "2. Click the face of the person. If the picture shows only one face, it is marked already.",
                "3. Enter the name. Names you used before are completed while you type (press ⌫ to reject the completion); the arrow in the field lists them all. The text above the field says whether the name is new. If the face looks like someone you named before, the name is filled in; check it.",
                "4. **Save and Find Pictures** stores the person and lists the pictures showing them. **Save Name** only stores the person.",
                "To correct a mistake, open the picture again and save another name, or choose **Remove Name**.",
                "**Not Relevant** marks the face as a bystander, or as something that is no face at all. It is drawn dashed, loses its name, is never suggested for a person and does not count for the question mark on the person icon. **Relevant**, or saving a name, takes the mark back.",
            ]),
            HelpSection("Search by name", [
                "**Pictures › Find Person by Name…** (⌥⌘P, also in the toolbar's **Find** menu) lists the persons you named before. Type part of a name or alias, choose the person and press **Find Pictures**. No picture needs to be selected.",
                "Turn off **Search new and changed pictures first** for a quick answer from the pictures already searched for faces.",
            ]),
            HelpSection("The Persons tab", [
                "**Persons** (⌘4) lists everyone you named, with aliases and the number of confirmed pictures. Select a person to edit the **name**, a **description** and **aliases** (one per line), and to see the confirmed pictures. **Save** (⌘S) stores the changes.",
                "An **alias** is another name of the same person, such as a nickname. It works wherever you enter a name: in the searches, the group filter, and when you name a face. A name or alias can belong to one person only.",
                "**Find Pictures…** looks for more pictures of the person in the Pictures tab. **Delete…** (⌫) deletes the person.",
                "The confirmed pictures have the context menu of the picture list, with **Show in Picture List** as in the Tags and Groups tabs. **Not …** there removes the name from the selected pictures, after asking, and remembers that these faces are not this person.",
                "Deleting a person removes the name from all pictures, after asking; pictures and files stay. If the person's pictures are listed, the list is emptied. Persons cannot be changed or deleted while a search runs in the Pictures tab.",
            ]),
            HelpSection("The result", [
                "Pictures you confirmed come first, then suggestions, the most similar first. Suggestions are not stored: select the right ones and choose **Confirm as …** in the context menu. Each confirmed picture makes later searches better.",
                "**Not …** in the context menu takes wrong pictures off the list and remembers that these faces are not this person. They can still be suggested for other persons, and the picture can be suggested again if another face in it looks similar. On confirmed pictures it also removes the name, after asking. To undo it, save the name again with **Find Person…**.",
                "The first search reads every picture and can take long. **Cancel** (Esc) keeps what was done; later searches only read new and changed files. Videos, web addresses and very small faces are left out.",
            ]),
            HelpSection("Privacy and setup", [
                "Everything happens on this Mac. Names, face positions and face data (numbers describing a face) are stored in your database. If its server is another computer, they are sent there; nothing is sent anywhere else.",
                "Two things are needed once: the tables for persons (`scripts/migrate_persons.sql`, `scripts/migrate_face_rejections.sql`, for aliases `scripts/migrate_person_aliases.sql` and, for faces that are not relevant, `scripts/migrate_ignored_faces.sql`) and the face recognition model (`make face-model`). The model is for non-commercial use only. The README describes both.",
            ]),
        ]
        case .files: [
            HelpSection("Context menu", [
                "Control-click pictures in the list, in the table or the thumbnails, or press ⌃Return to open the menu at the selected pictures (the arrow keys and Return choose an item):",
                "• **Open** (⌘O, ⌘↓, double-click): opens the files in their default apps.",
                "• **Open With**: lists the apps that can open the files; the default app comes first. **Other…** chooses any app.",
                "• **Quick Look** (Space, ⌘Y): previews the files; the arrow keys move through the list while the preview is open.",
                "• **Reveal in Finder** (⇧⌘R) and **Copy Path** (⌥⌘C).",
                "• **Find Person…** (⇧⌘P): names a face and finds more pictures of the person. See **Finding Persons**.",
                "• **Recalculate Hash**: reads the files again, e.g. after editing them, and updates their file and picture sizes.",
                "• **Unify Numbering…**: gives numbered file names the same number of digits. See **Unifying numbering** below.",
                "• **Change Paths…**: points the pictures to files you moved or converted, with a preview and **Undo**. See **Changing paths** below.",
                "Right-clicking a picture outside the selection selects it first. Missing files and web addresses are skipped.",
                "**Open** and **Open With** hand only pictures and videos to other apps. A stored path to anything else, such as an app or a script, is not opened, even through a link named like a picture; PicDB says which files it refused.",
            ]),
            HelpSection("Unifying numbering", [
                "Numbered files often have numbers of different lengths: *img-1*, *img-10*, *img-100*. Sorted by name, *img-10* comes before *img-2*. **Unify Numbering…** (context menu, **Pictures** menu) adds leading zeros, so the selected files are named *img-001*, *img-010*, *img-100*.",
                "Only the last number in a file name changes. All selected files with the same text before and after the number get as many digits as the longest number among them, also across folders; numbers are never shortened, and names without a number stay as they are.",
                "A sheet lists the new names before anything is renamed. The pictures' paths follow, and so does an identifier that was the file name; other identifiers stay. Files are skipped if they are missing or not local, or if their new name is taken by a file on disk or another picture. If a file cannot be renamed, the files renamed so far get their old names back.",
            ]),
            HelpSection("Changing paths", [
                "After moving a series of pictures to another folder or disk, or converting them to another format, the database still has the old paths. **Change Paths…** (context menu, **Pictures** menu) gives the selected pictures their new paths. It only changes the records: no file is moved or renamed.",
                "• **Replace Text** replaces every occurrence of a text in the path, e.g. */Volumes/Old/* with */Volumes/New/*.",
                "• **Regular Expression** replaces every match of a pattern. In the replacement, *$1*, *$2* … insert the parts in parentheses: *Find* `/(\\d{4})-(\\d{2})/` with `/$1/$2/` turns */2024-05/* into */2024/05/*.",
                "• **Change Extension** changes the extension of the file name, e.g. after converting TIFF files to JPEG: *From* `tif` (empty: any extension), *To* `jpg`.",
                "An identifier that is the file name follows the new name; other identifiers stay, unless **Also in identifiers that are not the file name** is on.",
                "The sheet lists every new path before anything changes, with the changed part in bold. A warning sign marks pictures without a file at the new path: they are left out unless you include them. Pictures are not changed if their new path belongs to another picture, if two of them would get the same path, or if the new extension is not one of a picture or video.",
                "**Recalculate hashes and sizes afterwards** reads the files at their new paths; it is on for **Change Extension**, as converted files have new contents.",
                "**Undo** in the sheet, or later **Pictures › Undo Path Change** while PicDB is open, gives the pictures their old paths, identifiers and hashes back. It changes nothing if one of the pictures was changed meanwhile. The log file lists every old and new path.",
            ]),
            HelpSection("Deleting", [
                "**Delete…** (⌫ in the list) removes the selected pictures and their tag and group assignments from the database. You choose whether the files stay on disk or go to the Trash. Before files go to the Trash, PicDB asks once more; you can turn this question off in Settings. Afterwards the next picture in the list is selected (the previous one at the end of the list), so you can go on with the keyboard.",
                "When a group loses its last picture, by deleting pictures or by removing them from it in the editor, PicDB asks whether to delete the group, too. Groups with subgroups are only offered if the subgroups go as well.",
            ]),
        ]
        case .importing: [
            HelpSection(nil, [
                "**Import New Pictures…** (⌘I) registers files that are not in the database yet.",
                "Choose a folder and whether to include its subfolders. PicDB imports up to **Max. records** files (from the filter), the first ones by path, so repeated imports work through a large folder step by step.",
                "Each file is hashed, so duplicates can be found later. A progress bar shows the hashing; afterwards a summary lists what was imported and what was skipped (already registered or unreadable files). The imported pictures appear in the list, ready for tagging.",
                "To tag every imported picture at once, choose a **Tag for imported pictures** in **PicDB › Settings…** (⌘,). The pictures get that tag and its parent tags. Each database has its own import tag; the import window shows which one applies.",
                "Supported file types: JPEG, PNG, GIF, BMP, TIFF, WebP, HEIC/HEIF, PSD/PSB, MP4, MPEG and QuickTime movies.",
            ]),
        ]
        case .tagsAndGroups: [
            HelpSection("Creating and editing", [
                "**New** (⌘N) creates a top-level entry, **New Below Selection** (⇧⌘N) a child of the selected one. Identifiers must be unique among siblings only: *2024* can exist below several parents.",
                "Select an entry to edit its identifier and description (several lines; Return starts a new one). The details show its full path, how many pictures have it, and sample pictures, as a table or as thumbnails (switch with the buttons above them; the Tags and Groups tabs share the choice, independent of the Pictures tab). They have the same context menu and keys as the picture list, including **Find Person…**, **Recalculate Hash** and **Delete…**.",
                "**Show in Picture List** (context menu, or the button above the pictures) shows the selected pictures in the Pictures tab, selected for editing. If the picture list is not empty, PicDB asks whether to **replace** its pictures or **append** the new ones; pictures already listed keep their place.",
                "For a group, you can also assign tags; they are saved at once.",
            ]),
            HelpSection("Flags", [
                "Flag up to five tags, each with a color: choose the color under **Flag** in the tag's details, or in **Flag** in its context menu. **None** or **Remove Flag** removes it. Flags belong to the database, so every Mac using it sees them.",
                "Pictures and groups with a flagged tag show a star in its color in front of their row, one place per flag in a fixed order; a flagged tag also counts for the tags below it. Point at the stars in the picture table to see the tags; click the column header to bring flagged pictures to the top. Thumbnails show the stars of their flagged tags on a badge in the top-left corner; their tooltip names the tags. Tags show their own flag.",
            ]),
            HelpSection("Moving", [
                "Drag an entry onto another to move it there, or use **Move to Top Level** in the context menu. PicDB asks before moving. Pictures and groups assigned to the entry follow its new parent chain.",
            ]),
            HelpSection("Deleting", [
                "**Delete…** (⌫ in the list) removes an entry and its assignments. Entries with children cannot be deleted; move or delete the children first.",
            ]),
            HelpSection("Filter", [
                "**Reset** (⌘R) clears filter, search and selection in the Groups, Tags and Persons tabs. Unsaved changes of the selected entry are discarded.",
                "The search field above the outline narrows it by name (⌘F jumps there). The filter section searches identifier and description with LIKE patterns; for groups it can also require tags. **Apply** (⌘L, or Return in a filter field) applies it.",
                "**Without pictures** in the filter finds tags or groups that no picture is assigned to, neither directly nor below them, e.g. to clean up unused entries. Entries above them are shown for orientation, even if they have pictures.",
                "For groups, **Person** finds those with pictures in which a person was identified: open **Filter**, enter a name, an alias or part of it (known names are completed) and press Return. Groups above a matching group match, too. Suggestions that were not confirmed do not count.",
                "**Add to Picture Filter** in the context menu of a tag or group, or **Pictures › Add Selected Tag/Group to Filter** (⇧⌘L) for the selected entry, marks it as required in the filter of the Pictures tab. Switch there with ⌘1 and load the pictures with ⌘L.",
            ]),
        ]
        case .shortcuts: []  // a table, see HelpContent.shortcuts
        case .settings: [
            HelpSection("Settings", [
                "**PicDB › Settings…** (⌘,) holds the default database, the log file, the tag for imported pictures and the question before files go to the Trash. The password is stored in the Keychain; leave it empty to use the PGPASSWORD environment variable or a matching line of `~/.pgpass` (as psql does; the file must be readable by you only, `chmod 600`).",
                "**Save** stores the log settings, the question before files go to the Trash and the tag for imported pictures, without reconnecting; log changes take effect after restarting PicDB. **Save and Reconnect**, available when the default database was changed, stores all settings and switches the open window to that database at once.",
                "**Tag for imported pictures** is assigned, with its parent tags, to every picture **Import New Pictures…** adds. It belongs to the open database, which its section names (it can differ from the default database, e.g. after starting with `--db`): it is chosen from that database's tags and kept for it by **Save**. While the default database is being changed, the choice is locked; choose the tag after **Save and Reconnect**.",
                "**Ask before moving files to the Trash** (on by default) makes deleting pictures with their files ask once more. **Save** stores the switch; no reconnect is needed.",
                "PicDB can be started on another database for one session: `open -n -a PicDB --args --db name` (also `--user`, `--host`, `--port`).",
            ]),
            HelpSection("Troubleshooting", [
                "**Cannot connect:** use **Test Connection** in Settings; check that the PostgreSQL server runs and accepts the user.",
                "**A picture shows “File not found”:** the file was moved or deleted. **Find Missing Files** lists all such pictures; correct the path in the editor or delete the picture.",
                "**Log file:** `~/.picdb/picdb_swift.log` by default. PicDB logs its start, imports, deletions and every error it shows.",
            ]),
        ]
        }
    }

    /// Whether the topic mentions `query` (case- and diacritic-insensitive).
    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        var texts: [String] = [title]
        for section in sections {
            texts.append(section.heading ?? "")
            texts += section.paragraphs
        }
        if self == .shortcuts {
            for group in HelpContent.shortcuts {
                texts.append(group.title)
                texts += group.entries.flatMap { [$0.keys, $0.action] }
            }
        }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return texts.contains { $0.range(of: query, options: options) != nil }
    }
}

struct HelpSection: Hashable {
    let heading: String?
    let paragraphs: [String]

    init(_ heading: String?, _ paragraphs: [String]) {
        self.heading = heading
        self.paragraphs = paragraphs
    }
}

enum HelpContent {
    struct ShortcutGroup: Hashable {
        let title: String
        let entries: [Shortcut]
    }

    struct Shortcut: Hashable {
        let keys: String
        let action: String
    }

    static let shortcuts: [ShortcutGroup] = [
        ShortcutGroup(title: "Window", entries: [
            Shortcut(keys: "⌘1  ⌘2  ⌘3  ⌘4", action: "Pictures, Groups, Tags, Persons tab"),
            Shortcut(keys: "⌘F", action: "Edit the filter or search field"),
            Shortcut(keys: "⌥⌘F", action: "Go to the picture list (selects the first picture)"),
            Shortcut(keys: "⌥⌘1  ⌥⌘2", action: "Pictures as table, as thumbnails"),
            Shortcut(keys: "⌘,", action: "Settings"),
            Shortcut(keys: "⌘?", action: "PicDB Help"),
        ]),
        ShortcutGroup(title: "Pictures", entries: [
            Shortcut(keys: "⌘L  or  Return", action: "Load pictures matching the filter"),
            Shortcut(keys: "⌘R", action: "Reset the filter (and the list or selection) of the current tab"),
            Shortcut(keys: "⇧⌘M", action: "Find missing files"),
            Shortcut(keys: "⇧⌘H", action: "Find modified files"),
            Shortcut(keys: "⇧⌘D", action: "Find duplicates"),
            Shortcut(keys: "⇧⌘U", action: "Find pictures without tags"),
            Shortcut(keys: "⇧⌘P", action: "Find a person in the selected picture"),
            Shortcut(keys: "⌥⌘P", action: "Find a person by name"),
            Shortcut(keys: "⌘I", action: "Import new pictures"),
            Shortcut(keys: "⌘S", action: "Save the editor's changes"),
            Shortcut(keys: "Esc", action: "Cancel a running search"),
        ]),
        ShortcutGroup(title: "Picture list", entries: [
            Shortcut(keys: "⌘O  or  ⌘↓", action: "Open"),
            Shortcut(keys: "Home  or  ⌥↑", action: "First picture (⇧ extends the selection)"),
            Shortcut(keys: "End  or  ⌥↓", action: "Last picture (⇧ extends the selection)"),
            Shortcut(keys: "Page Down  or  ⌃F", action: "One page down (selection moves along)"),
            Shortcut(keys: "Page Up  or  ⌃B", action: "One page up (selection moves along)"),
            Shortcut(keys: "Space  or  ⌘Y", action: "Quick Look"),
            Shortcut(keys: "⇧⌘R", action: "Reveal in Finder"),
            Shortcut(keys: "⌥⌘C", action: "Copy path"),
            Shortcut(keys: "⌫", action: "Delete…"),
            Shortcut(keys: "⌃Return", action: "Context menu for the selection"),
        ]),
        ShortcutGroup(title: "Tags and groups", entries: [
            Shortcut(keys: "⌘N", action: "New top-level entry"),
            Shortcut(keys: "⇧⌘N", action: "New entry below the selection"),
            Shortcut(keys: "⌘L  or  Return", action: "Apply the filter"),
            Shortcut(keys: "⇧⌘L", action: "Add the selected entry to the picture filter"),
            Shortcut(keys: "⌘S", action: "Save the entry"),
            Shortcut(keys: "⌫", action: "Delete…"),
        ]),
    ]
}
