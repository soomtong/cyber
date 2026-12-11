use meta

const s = meta.load('../assets/file.txt')
print(s.len())

--cytest: error
--CompileError: `meta.load` reads files under the directory of the main source. `../assets/file.txt` leaves it. Copy the file next to the script, or pass its contents to the script.
--
--@MainPath():3:11:
--const s = meta.load('../assets/file.txt')
--          ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
