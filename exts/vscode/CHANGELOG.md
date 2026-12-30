# Change Log

All notable changes to the "cyber" extension will be documented in this file.

Check [Keep a Changelog](http://keepachangelog.com/) for recommendations on how to structure this file.

## [0.2.0]

- The server is found in `PATH` and where the installers put it. `cyber.lsp.path` is only needed for a build of your own.
- "Cyber: Run File" (also the run button in the title of the editor) and the setting `cyber.path`.
- "Cyber: Show Language Server Output" and the setting `cyber.trace.server`.
- A language status item with the name and the version of the server.
- The line after one that ends with `:` is indented.
- With `cyber-lsp` after 0.5.18: Go to Type Definition, Go to Implementations, Expand Selection by structure, links on
  the paths of `use` statements, completion of the names in `use { a, b } from 'mod'`, and modules that change outside
  of the editor are checked again.

## [0.1.0]

- Initial release