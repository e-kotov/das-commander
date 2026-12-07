# CSVCore: the CSV engine of CSV Quick Look

`CSVScanner.swift` and `CSVDocument.swift` are copied unchanged from CSV Quick Look:

- Repository: https://github.com/e-kotov/csv-quick-look (a fork of https://github.com/adamorad/csv-quick-look)
- Branch: `perf/incremental-loading`
- Commit: `47463bd8d6a05ed71709934a7f0d3509b3f3e8ba` (also in `SOURCE_COMMIT`)
- Source paths: `Shared/CSVScanner.swift`, `Shared/CSVDocument.swift`

They read a CSV or TSV file on demand: the first rows at once, the rest indexed in the background,
and filter and sort over the whole file. The engine is tested in its own repository with
`swift test`.

The Viewer's Table mode uses them through `../TableModeHost.swift`, adapted from that repository's
`CSVQLExtension/PreviewViewController.swift`, and the page in `../../resources/TableMode`
(`table.html`, `table.js`, `table.css`), adapted from `CSVQLExtension/Resources/preview.html`,
`table.js` and `style.css` at the same commit. Anything Das Commander needs beyond the engine goes
into those files, never into the two engine files.

## Updating

Keep the two files byte-identical to a commit of the source repository, so an update is a plain copy:

```sh
src=<path to a csv-quick-look checkout>
commit=<commit to take>
for f in CSVScanner.swift CSVDocument.swift; do
    git -C "$src" show "$commit:Shared/$f" > Source/Viewer/source/CSVCore/$f
done
git -C "$src" show "$commit:LICENSE" > Source/Viewer/resources/TableMode/LICENSE-CSV-Quick-Look.txt
```

Then put the new commit into `SOURCE_COMMIT` and above, and check the copy:

```sh
Scripts/check_csv_core_copy.py --source <path to a csv-quick-look checkout>
```

The check compares both files, and the licence shipped with the table's page, with the commit named
in `SOURCE_COMMIT`. Without `--source` (or the
`CSV_QUICK_LOOK_DIR` variable) it skips the comparison and says so.

## Licence

CSV Quick Look is distributed under the MIT licence. The app ships the notice in the Viewer's
resources (`resources/TableMode/LICENSE-CSV-Quick-Look.txt`) and in the About panel's credits
(`Resources/Base.lproj/Credits.rtf` of the app):

```
MIT License

Copyright (c) 2025 Adam Morad

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
