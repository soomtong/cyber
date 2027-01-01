use os
use c
use meta

use core 'windows/windows.cy'
use kernel32 'windows/kernel32.cy'

--| Windows-specific OS implementations.
--|
--| ## Purpose:
--| Provides Windows-specific implementations of OS operations using Win32 API.
--| This module can be conditionally imported by os.cy on Windows platforms.
--|
--| ## Key Implementations:
--| - Error code translation (Win32 error codes to Cyber errors)
--| - UTF-8 to UTF-16LE string conversion
--| - File operations using Win32 API (standalone functions)
--| - Directory operations using Win32 API

type HANDLE = core.HANDLE
type DWORD = core.DWORD
type WCHAR = core.WCHAR
type LARGE_INTEGER = core.LARGE_INTEGER
const FALSE = core.FALSE

-- The error of the last failed Windows call. See `os.from_win32_error`.
fn fromWin32Error() -> os.Error:
    err := kernel32.GetLastError()
    if err == core.ERROR_SUCCESS:
        panic('expected error')
    return from_win32_error(int(err))

--| Converts a Windows error code (`GetLastError`) to the standard error name. See `os.from_errno`.
fn from_win32_error(code int) -> os.Error:
    -- A Windows error code is a `DWORD`. A code outside it has no name.
    if code < 0 or code > 0xffffffff:
        return error.Unknown
    return switch DWORD(code):
        case core.ERROR_FILE_NOT_FOUND, core.ERROR_PATH_NOT_FOUND => error.NotFound
        case core.ERROR_ACCESS_DENIED, core.ERROR_SHARING_VIOLATION, core.ERROR_PRIVILEGE_NOT_HELD => error.PermissionDenied
        -- `read_link` of a path that is not a link: `EINVAL` on POSIX.
        case core.ERROR_NOT_A_REPARSE_POINT => error.InvalidArgument
        case core.ERROR_ALREADY_EXISTS, core.ERROR_FILE_EXISTS => error.AlreadyExists
        case core.ERROR_DIRECTORY => error.NotADirectory
        case core.ERROR_DIR_NOT_EMPTY => error.DirectoryNotEmpty
        case core.ERROR_DISK_FULL, core.ERROR_HANDLE_DISK_FULL => error.NoSpace
        case core.ERROR_WRITE_PROTECT => error.ReadOnly
        case core.ERROR_FILENAME_EXCED_RANGE => error.NameTooLong
        case core.ERROR_TOO_MANY_OPEN_FILES => error.TooManyOpenFiles
        case core.ERROR_BUSY => error.Busy
        case core.ERROR_NOT_SAME_DEVICE => error.CrossesDevices
        case core.ERROR_TIMEOUT => error.TimedOut
        case core.ERROR_BROKEN_PIPE, core.ERROR_NO_DATA => error.BrokenPipe
        case core.ERROR_NOT_ENOUGH_MEMORY, core.ERROR_OUTOFMEMORY => error.OutOfMemory
        case core.ERROR_INVALID_PARAMETER, core.ERROR_INVALID_HANDLE, core.ERROR_INVALID_NAME => error.InvalidArgument
        case core.ERROR_NOT_SUPPORTED, core.ERROR_CALL_NOT_IMPLEMENTED => error.Unsupported
        case core.WSAEINTR => error.Interrupted
        case core.WSAEACCES => error.PermissionDenied
        case core.WSAEINVAL, core.WSAENOTSOCK => error.InvalidArgument
        case core.WSAEMFILE => error.TooManyOpenFiles
        case core.WSAEWOULDBLOCK => error.WouldBlock
        case core.WSAEADDRINUSE => error.AddressInUse
        case core.WSAENETUNREACH, core.WSAEHOSTUNREACH, core.WSAEADDRNOTAVAIL, core.WSAENETDOWN => error.Unreachable
        case core.WSAECONNABORTED, core.WSAECONNRESET, core.WSAENOTCONN => error.ConnectionReset
        case core.WSAENOBUFS => error.OutOfMemory
        case core.WSAESHUTDOWN => error.BrokenPipe
        case core.WSAETIMEDOUT => error.TimedOut
        case core.WSAECONNREFUSED => error.ConnectionRefused
        case core.WSAHOST_NOT_FOUND, core.WSATRY_AGAIN, core.WSANO_RECOVERY, core.WSANO_DATA => error.HostNotFound
        else => error.Unknown

-- Convert UTF-8 string to UTF-16LE for Windows APIs
-- Full Unicode implementation with surrogate pair support
-- A surrogate in the UTF-8 text is `error.InvalidArgument`, even one of a pair.
-- 
-- UTF-8 Encoding Rules:
-- 1-byte: 0xxxxxxx (ASCII, U+0000 to U+007F)
-- 2-byte: 110xxxxx 10xxxxxx (U+0080 to U+07FF)
-- 3-byte: 1110xxxx 10xxxxxx 10xxxxxx (U+0800 to U+FFFF, excluding surrogates)
-- 4-byte: 11110xxx 10xxxxxx 10xxxxxx 10xxxxxx (U+10000 to U+10FFFF)
--
-- UTF-16LE Encoding Rules:
-- BMP (U+0000 to U+D7FF, U+E000 to U+FFFF): Single 16-bit code unit
-- Supplementary (U+10000 to U+10FFFF): Surrogate pair (high + low)
-- High surrogate: 0xD800-0xDBFF, Low surrogate: 0xDC00-0xDFFF
fn utf8ToUtf16Le(utf8 str) -> os.Error![]WCHAR:
    utf8_len := utf8.len()
    if utf8_len == 0:
        -- Empty string - just null terminator
        return []WCHAR{0}
    
    -- Estimate buffer size (worst case: all ASCII = same length, +1 for null)
    -- Non-ASCII text needs less space: 2 or 3 bytes of UTF-8 become 1 unit, and 4 bytes become 2 (a surrogate pair).
    estimated_size := utf8_len + 1
    buf := []WCHAR(estimated_size, 0)
    
    var utf8_idx int = 0
    var utf16_idx int = 0
    
    while utf8_idx < utf8_len:
        byte1 := utf8[utf8_idx]
        var codepoint int = 0
        var bytes_to_read int = 0
        
        -- Decode UTF-8 sequence to Unicode codepoint
        if (byte1 && 0x80) == 0:
            -- 1-byte sequence: 0xxxxxxx (ASCII)
            -- Mask: 0x80 = 10000000, result 0 = ASCII character
            -- Extract: byte1 & 0x7F = 01111111 (7 bits of payload)
            codepoint = int(byte1)
            bytes_to_read = 1
        else:
            if (byte1 && 0xE0) == 0xC0:
                -- 2-byte sequence: 110xxxxx 10xxxxxx
                -- Mask: 0xE0 = 11100000, result 110xxxxx = 2-byte start
                -- Extract: byte1 & 0x1F = 00011111 (5 bits from first byte)
                -- Extract: byte2 & 0x3F = 00111111 (6 bits from second byte)
                -- Combine: (5 bits << 6) | 6 bits = 11 bits total (U+0080 to U+07FF)
                if utf8_idx + 1 >= utf8_len:
                    return error.InvalidArgument  -- Truncated sequence
                byte2 := utf8[utf8_idx + 1]
                if (byte2 && 0xC0) != 0x80:
                    return error.InvalidArgument  -- Invalid continuation byte
                codepoint = (int(byte1 && 0x1F) << 6) || int(byte2 && 0x3F)
                bytes_to_read = 2
                -- Check for overlong encoding (must use shortest possible encoding)
                if codepoint < 0x80:
                    return error.InvalidArgument
            else:
                if (byte1 && 0xF0) == 0xE0:
                    -- 3-byte sequence: 1110xxxx 10xxxxxx 10xxxxxx
                    -- Mask: 0xF0 = 11110000, result 1110xxxx = 3-byte start
                    -- Extract: byte1 & 0x0F = 00001111 (4 bits from first byte)
                    -- Extract: byte2 & 0x3F = 00111111 (6 bits from second byte)
                    -- Extract: byte3 & 0x3F = 00111111 (6 bits from third byte)
                    -- Combine: (4 bits << 12) | (6 bits << 6) | 6 bits = 16 bits total
                    if utf8_idx + 2 >= utf8_len:
                        return error.InvalidArgument
                    byte2 := utf8[utf8_idx + 1]
                    byte3 := utf8[utf8_idx + 2]
                    if (byte2 && 0xC0) != 0x80 or (byte3 && 0xC0) != 0x80:
                        return error.InvalidArgument
                    codepoint = (int(byte1 && 0x0F) << 12) || (int(byte2 && 0x3F) << 6) || int(byte3 && 0x3F)
                    bytes_to_read = 3
                    -- Check for overlong encoding and surrogate range (U+D800-U+DFFF reserved)
                    if codepoint < 0x800 or (codepoint >= 0xD800 and codepoint <= 0xDFFF):
                        return error.InvalidArgument
                else:
                    if (byte1 && 0xF8) == 0xF0:
                        -- 4-byte sequence: 11110xxx 10xxxxxx 10xxxxxx 10xxxxxx
                        -- Mask: 0xF8 = 11111000, result 11110xxx = 4-byte start
                        -- Extract: byte1 & 0x07 = 00000111 (3 bits from first byte)
                        -- Extract: bytes 2-4 each contribute 6 bits
                        -- Combine: (3 bits << 18) | (6 bits << 12) | (6 bits << 6) | 6 bits = 21 bits total
                        if utf8_idx + 3 >= utf8_len:
                            return error.InvalidArgument
                        byte2 := utf8[utf8_idx + 1]
                        byte3 := utf8[utf8_idx + 2]
                        byte4 := utf8[utf8_idx + 3]
                        if (byte2 && 0xC0) != 0x80 or (byte3 && 0xC0) != 0x80 or (byte4 && 0xC0) != 0x80:
                            return error.InvalidArgument
                        codepoint = (int(byte1 && 0x07) << 18) || (int(byte2 && 0x3F) << 12) || (int(byte3 && 0x3F) << 6) || int(byte4 && 0x3F)
                        bytes_to_read = 4
                        -- Check for overlong encoding and valid Unicode range (U+10000 to U+10FFFF)
                        if codepoint < 0x10000 or codepoint > 0x10FFFF:
                            return error.InvalidArgument
                    else:
                        -- Invalid UTF-8 start byte (doesn't match any valid pattern)
                        return error.InvalidArgument
        
        -- Encode codepoint to UTF-16LE
        if codepoint < 0x10000:
            -- BMP character - single UTF-16 code unit
            -- Ensure buffer has space
            if utf16_idx >= buf.len():
                -- Grow buffer (double size for efficiency)
                new_buf := []WCHAR(buf.len() * 2, 0)
                for 0..buf.len() |i|:
                    new_buf[i] = buf[i]
                buf = new_buf
            buf[utf16_idx] = WCHAR(codepoint)
            utf16_idx += 1
        else:
            -- Supplementary character - surrogate pair needed
            -- Ensure buffer has space for 2 code units
            while utf16_idx + 1 >= buf.len():
                new_buf := []WCHAR(buf.len() * 2, 0)
                for 0..buf.len() |i|:
                    new_buf[i] = buf[i]
                buf = new_buf
            
            -- Calculate surrogate pair using UTF-16 surrogate algorithm
            -- Formula: codepoint - 0x10000 = 20-bit value (10 high bits + 10 low bits)
            -- High surrogate: 0xD800 + (high 10 bits)
            -- Low surrogate:  0xDC00 + (low 10 bits)
            adjusted := codepoint - 0x10000
            high_surrogate := WCHAR(0xD800 + (adjusted >> 10))      -- Extract high 10 bits
            low_surrogate := WCHAR(0xDC00 + (adjusted && 0x3FF))    -- Extract low 10 bits
            
            buf[utf16_idx] = high_surrogate
            buf[utf16_idx + 1] = low_surrogate
            utf16_idx += 2
        
        utf8_idx += bytes_to_read
    
    -- Add null terminator (Windows APIs expect null-terminated strings)
    if utf16_idx >= buf.len():
        new_buf := []WCHAR(utf16_idx + 1, 0)
        for 0..utf16_idx |i|:
            new_buf[i] = buf[i]
        buf = new_buf
    buf[utf16_idx] = WCHAR(0)
    
    -- Return exact-sized buffer (copy to avoid wasted space)
    result := []WCHAR(utf16_idx + 1, 0)
    for 0..(utf16_idx + 1) |i|:
        result[i] = buf[i]
    
    return result

-- A path as a NUL-terminated UTF-16LE string for a Windows call that takes one. A path that is 248 units or more when
-- it is absolute (the limit of `CreateDirectoryW`, under the 260 of `MAX_PATH`) is made absolute and gets the `\\?\`
-- prefix, which the calls take up to 32767 units, as Go and Rust do. Another path goes as it is, and so does one that
-- has a prefix already or that `GetFullPathNameW` refuses: the call that takes it then gives the error.
fn pathToUtf16Le(path str) -> os.Error![]WCHAR:
    path16 := utf8ToUtf16Le(path)!
    if hasDevicePrefix(path16) or (path16.len() - 1 < 248 and isAbsolute16(path16)):
        return path16
    -- `GetFullPathNameW` does to the path what Windows does to one without the prefix: `/` becomes `\`, `.` and `..`
    -- go away, and a relative path, which can be short while the directory it is in is long, is joined to the
    -- current directory.
    size := kernel32.GetFullPathNameW(path16.ptr, 0, none, none)
    if size == 0:
        return path16
    full := []WCHAR(size, 0)
    n := int(kernel32.GetFullPathNameW(path16.ptr, size, full.ptr, none))
    -- `n >= size`: the current directory changed between the two calls.
    if n == 0 or n >= int(size) or n < 248:
        return path16
    if hasDevicePrefix(full):
        -- `//?/C:/...` comes back as `\\?\C:\...`, which Windows takes.
        return full[0..n + 1]
    bs := WCHAR(92)
    if full[0] == bs and full[1] == bs:
        -- `\\server\share\...` becomes `\\?\UNC\server\share\...`.
        return prefixed16('\\\\?\\UNC', full[1..n + 1])
    if full[1] == WCHAR(58) and full[2] == bs:
        return prefixed16('\\\\?\\', full[0..n + 1])
    return path16

-- Whether `p` is `C:\...` or `\\server\...`, with `/` or `\`, which Windows does not join to the current directory.
-fn isAbsolute16(p []WCHAR) -> bool:
    if p.len() < 3:
        return false
    if p[1] == WCHAR(58):
        return p.len() >= 4 and isSep16(p[2])
    return isSep16(p[0]) and isSep16(p[1])

-fn isSep16(c WCHAR) -> bool:
    return c == WCHAR(92) or c == WCHAR(47)

-- Whether `p` starts with `\\?\`, `\??\` or `\\.\`, which Windows does not change.
-fn hasDevicePrefix(p []WCHAR) -> bool:
    if p.len() < 5 or p[0] != WCHAR(92) or p[3] != WCHAR(92):
        return false
    q := WCHAR(63)
    return (p[1] == WCHAR(92) and (p[2] == q or p[2] == WCHAR(46))) or (p[1] == q and p[2] == q)

-- The ASCII `prefix` and then `rest`, which ends with its NUL.
-fn prefixed16(prefix str, rest []WCHAR) -> []WCHAR:
    out := []WCHAR(prefix.len() + rest.len(), 0)
    for 0..prefix.len() |i|:
        out[i] = WCHAR(prefix[i])
    for 0..rest.len() |i|:
        out[prefix.len() + i] = rest[i]
    return out

-- Convert UTF-16LE string to UTF-8
-- Full Unicode implementation with surrogate pair support
-- An unpaired surrogate is `error.InvalidArgument`, unlike in the WTF-16LE of Windows.
--
-- UTF-16LE Decoding Rules:
-- BMP characters (U+0000 to U+D7FF, U+E000 to U+FFFF): Single 16-bit unit
-- Surrogate pairs: High (0xD800-0xDBFF) + Low (0xDC00-0xDFFF) = Supplementary (U+10000-U+10FFFF)
-- Invalid: Unpaired surrogates, wrong order, or reserved ranges
--
-- UTF-8 Encoding Rules:
-- 1-byte: 0xxxxxxx (U+0000 to U+007F)
-- 2-byte: 110xxxxx 10xxxxxx (U+0080 to U+07FF)
-- 3-byte: 1110xxxx 10xxxxxx 10xxxxxx (U+0800 to U+FFFF)
-- 4-byte: 11110xxx 10xxxxxx 10xxxxxx 10xxxxxx (U+10000 to U+10FFFF)
fn utf16LeToUtf8(utf16 []WCHAR) -> os.Error!str:
    -- Find null terminator (Windows APIs return null-terminated strings)
    var utf16_len int = 0
    while utf16_len < utf16.len() and utf16[utf16_len] != 0:
        utf16_len += 1
    
    if utf16_len == 0:
        return ''
    
    -- Estimate buffer size (worst case: each UTF-16 unit → 3 bytes UTF-8)
    -- BMP characters: max 3 bytes, Surrogate pairs: 4 bytes total
    estimated_size := utf16_len * 3
    buf := []byte(estimated_size, 0)
    
    var utf16_idx int = 0
    var utf8_idx int = 0
    
    while utf16_idx < utf16_len:
        unit1 := int(utf16[utf16_idx])
        var codepoint int = 0
        
        -- Check if this is a high surrogate (0xD800-0xDBFF)
        if unit1 >= 0xD800 and unit1 <= 0xDBFF:
            -- High surrogate - must be followed by low surrogate
            -- High surrogates indicate the start of a supplementary character
            if utf16_idx + 1 >= utf16_len:
                return error.InvalidArgument  -- Unpaired high surrogate (EOF)
            
            unit2 := int(utf16[utf16_idx + 1])
            if unit2 < 0xDC00 or unit2 > 0xDFFF:
                return error.InvalidArgument  -- Invalid low surrogate range
            
            -- Decode surrogate pair to codepoint using UTF-16 algorithm
            -- Formula: codepoint = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
            -- Extract 10 bits from each surrogate and combine with 0x10000 offset
            high := unit1 - 0xD800      -- High surrogate: extract 10 payload bits
            low := unit2 - 0xDC00       -- Low surrogate: extract 10 payload bits
            codepoint = 0x10000 + (high << 10) + low
            utf16_idx += 2              -- Consumed both surrogate units
        else:
            if unit1 >= 0xDC00 and unit1 <= 0xDFFF:
                -- Unpaired low surrogate (invalid without preceding high surrogate)
                return error.InvalidArgument
            else:
                -- BMP character (not a surrogate, U+0000 to U+FFFF excluding surrogate range)
                codepoint = unit1
                utf16_idx += 1
        
        -- Encode codepoint to UTF-8 using variable-length encoding
        -- Ensure buffer has enough space (max 4 bytes per codepoint)
        while utf8_idx + 4 >= buf.len():
            new_buf := []byte(buf.len() * 2, 0)
            for 0..buf.len() |i|:
                new_buf[i] = buf[i]
            buf = new_buf
        
        if codepoint < 0x80:
            -- 1-byte sequence: 0xxxxxxx (ASCII)
            -- Direct encoding: 7 bits fit in single byte
            buf[utf8_idx] = byte(codepoint)
            utf8_idx += 1
        else:
            if codepoint < 0x800:
                -- 2-byte sequence: 110xxxxx 10xxxxxx
                -- First byte: 110 + 5 bits (codepoint >> 6)
                -- Second byte: 10 + 6 bits (codepoint & 0x3F)
                buf[utf8_idx] = byte(0xC0 || (codepoint >> 6))      -- 110xxxxx
                buf[utf8_idx + 1] = byte(0x80 || (codepoint && 0x3F)) -- 10xxxxxx
                utf8_idx += 2
            else:
                if codepoint < 0x10000:
                    -- 3-byte sequence: 1110xxxx 10xxxxxx 10xxxxxx
                    -- First byte: 1110 + 4 bits (codepoint >> 12)
                    -- Second byte: 10 + 6 bits ((codepoint >> 6) & 0x3F)
                    -- Third byte: 10 + 6 bits (codepoint & 0x3F)
                    buf[utf8_idx] = byte(0xE0 || (codepoint >> 12))               -- 1110xxxx
                    buf[utf8_idx + 1] = byte(0x80 || ((codepoint >> 6) && 0x3F)) -- 10xxxxxx
                    buf[utf8_idx + 2] = byte(0x80 || (codepoint && 0x3F))        -- 10xxxxxx
                    utf8_idx += 3
                else:
                    -- 4-byte sequence: 11110xxx 10xxxxxx 10xxxxxx 10xxxxxx
                    -- First byte: 11110 + 3 bits (codepoint >> 18)
                    -- Second byte: 10 + 6 bits ((codepoint >> 12) & 0x3F)
                    -- Third byte: 10 + 6 bits ((codepoint >> 6) & 0x3F)
                    -- Fourth byte: 10 + 6 bits (codepoint & 0x3F)
                    buf[utf8_idx] = byte(0xF0 || (codepoint >> 18))               -- 11110xxx
                    buf[utf8_idx + 1] = byte(0x80 || ((codepoint >> 12) && 0x3F)) -- 10xxxxxx
                    buf[utf8_idx + 2] = byte(0x80 || ((codepoint >> 6) && 0x3F))  -- 10xxxxxx
                    buf[utf8_idx + 3] = byte(0x80 || (codepoint && 0x3F))        -- 10xxxxxx
                    utf8_idx += 4
    
    -- Return exact-sized string (copy to avoid wasted space)
    result := []byte(utf8_idx, 0)
    for 0..utf8_idx |i|:
        result[i] = buf[i]
    
    return str(result)

fn create_file(path str, truncate bool) -> os.Error!os.File:
    path16 := pathToUtf16Le(path)!
    
    access := core.GENERIC_READ || core.GENERIC_WRITE
    share := core.FILE_SHARE_READ || core.FILE_SHARE_WRITE
    disposition := if (truncate) core.CREATE_ALWAYS else core.OPEN_ALWAYS
    
    handle := kernel32.CreateFileW(
        path16.ptr,
        access,
        share,
        none,
        disposition,
        core.FILE_ATTRIBUTE_NORMAL,
        none  -- hTemplateFile (no template)
    )
    
    -- INVALID_HANDLE_VALUE is (HANDLE)-1.
    if as[int] handle == -1:
        return open_error(path16.ptr)
    
    return os.File{fd: handle}

-- The error of a failed `CreateFileW` of `path16`. Windows refuses a directory with `ERROR_ACCESS_DENIED`, where POSIX
-- gives `EISDIR`.
-fn open_error(path16 core.LPCWSTR) -> os.Error:
    code := kernel32.GetLastError()
    if code == core.ERROR_ACCESS_DENIED:
        attrs := kernel32.GetFileAttributesW(path16)
        if attrs != DWORD(4294967295) and (attrs && core.FILE_ATTRIBUTE_DIRECTORY) != 0:
            return error.IsADirectory
    return from_win32_error(int(code))

-- Opens a file in `mode`. The file must exist, but `.append` creates it when it does not.
fn open_file(path str, mode os.OpenMode) -> os.Error!os.File:
    path16 := pathToUtf16Le(path)!
    access := switch mode:
        case .read       => core.GENERIC_READ
        case .write      => core.GENERIC_WRITE
        case .read_write => core.GENERIC_READ || core.GENERIC_WRITE
        -- Without `GENERIC_WRITE`, each write goes to the end of the file.
        case .append     => core.FILE_APPEND_DATA
    share := core.FILE_SHARE_READ || core.FILE_SHARE_WRITE
    disposition := if (mode == .append) core.OPEN_ALWAYS else core.OPEN_EXISTING
    handle := kernel32.CreateFileW(path16.ptr, access, share, none, disposition, core.FILE_ATTRIBUTE_NORMAL, none)
    -- INVALID_HANDLE_VALUE is (HANDLE)-1, check by casting to int
    if as[int] handle == -1:
        return open_error(path16.ptr)
    return {fd: handle}

-- Get current directory.
fn cwd() -> os.Error!str:
    -- First call to get required buffer size
    size := kernel32.GetCurrentDirectoryW(0, none)
    if size == 0:
        return fromWin32Error()
    
    -- Allocate buffer and get actual path
    buf := []WCHAR(size, 0)
    result := kernel32.GetCurrentDirectoryW(size, buf.ptr)
    if result == 0 or result > size:
        return fromWin32Error()
    
    return utf16LeToUtf8(buf)

-- Change current directory.
fn set_cwd(path str) -> os.Error!void:
    path16 := utf8ToUtf16Le(path)!
    if kernel32.SetCurrentDirectoryW(path16.ptr) == core.FALSE:
        return fromWin32Error()

-- Get executable path on Windows
fn getExePathWindows() -> os.Error!str:
    -- Windows MAX_PATH is 260, but we use larger buffer for long paths
    buf := []WCHAR(32768, 0)
    
    size := kernel32.GetModuleFileNameW(none, buf.ptr, kernel32.DWORD(buf.len()))
    if size == 0:
        return fromWin32Error()
    
    return utf16LeToUtf8(buf[0..size])!

-- Check file access on Windows
fn access_file(path str) -> os.Error!void:
    path16 := pathToUtf16Le(path)!
    
    attrs := kernel32.GetFileAttributesW(path16.ptr)
    -- GetFileAttributesW returns INVALID_FILE_ATTRIBUTES (0xFFFFFFFF) on error
    -- Compare directly with the constant value as DWORD
    if attrs == kernel32.DWORD(4294967295):  -- 0xFFFFFFFF as decimal
        return fromWin32Error()

--| Read bytes from file into buffer.
--| Returns number of bytes actually read.
--| Returns 0 when end of file is reached.
fn read_file(handle HANDLE, buf [&]byte) -> os.Error!int:
    var bytes_read DWORD = 0
    
    result := kernel32.ReadFile(
        handle,
        as buf.base,
        DWORD(buf.length),
        &bytes_read,
        none  -- No overlapped I/O
    )
    
    if result == FALSE:
        return fromWin32Error()
    
    return as[int] bytes_read

--| Write bytes from buffer to file.
--| Returns number of bytes actually written.
fn write_file(handle HANDLE, buf []byte) -> os.Error!int:
    var bytes_written DWORD = 0
    
    result := kernel32.WriteFile(
        handle,
        as buf.ptr,
        DWORD(buf.len()),
        &bytes_written,
        none
    )
    
    if result == FALSE:
        return fromWin32Error()
    
    return as[int] bytes_written

--| Write string to file (convenience wrapper).
fn write_file_str(handle HANDLE, val str) -> os.Error!int:
    var bytes_written DWORD = 0
    result := kernel32.WriteFile(handle, as val.ptr, DWORD(val.len()), &bytes_written, none)
    if result == FALSE:
        return fromWin32Error()
    return as[int] bytes_written

--| Seek to position relative to current location.
fn seek_file(handle HANDLE, offset int) -> os.Error!void:
    return seek_file(handle, offset, core.FILE_CURRENT)

--| Seek to absolute position from start.
--| A negative offset is `error.InvalidArgument`.
fn seek_file_from_start(handle HANDLE, offset int) -> os.Error!void:
    if offset < 0:
        return error.InvalidArgument
    return seek_file(handle, offset, core.FILE_BEGIN)

--| Seek to position relative to end.
--| A positive offset is `error.InvalidArgument`.
fn seek_file_from_end(handle HANDLE, offset int) -> os.Error!void:
    if offset > 0:
        return error.InvalidArgument
    return seek_file(handle, offset, core.FILE_END)

--| Internal seek implementation using SetFilePointerEx.
fn seek_file(handle HANDLE, offset int, whence DWORD) -> os.Error!void:
    -- Create LARGE_INTEGER for 64-bit offset
    var distance kernel32.LARGE_INTEGER = undef
    distance.QuadPart = offset
    
    var new_pos kernel32.LARGE_INTEGER = undef
    
    result := kernel32.SetFilePointerEx(
        handle,
        distance,
        &new_pos,
        whence
    )
    
    if result == FALSE:
        return fromWin32Error()

--| Windows directory iterator state.
--| Uses FindFirstFileW/FindNextFileW pattern.
--| The path of the directory is not stored here, to avoid string reference counting issues.
--| next() reads dir.path instead, since Dir is passed by reference.
type DirIteratorImpl:
    handle HANDLE = none
    find_data core.WIN32_FIND_DATAW
    first_call bool = true

--| Get next directory entry.
--| Returns none when no more entries.
--| Automatically skips '.' and '..' entries.
fn (&DirIteratorImpl) next(dir &os.Dir) -> os.Error!?os.DirEntry:
    if self.first_call:
        -- First call - initialize FindFirstFileW
        -- Use dir.path directly to avoid string copy/double-free issues
        pattern := dir.path + "\\*"
        pattern16 := pathToUtf16Le(pattern)!
        handle := kernel32.FindFirstFileW(pattern16.ptr, &self.find_data)
        -- It fails with INVALID_HANDLE_VALUE, (HANDLE)-1.
        if as[int] handle == -1:
            return fromWin32Error()
        self.handle = handle
        self.first_call = false
    else:
        -- Subsequent calls - use FindNextFileW
        if kernel32.FindNextFileW(self.handle, &self.find_data) == FALSE:
            err := kernel32.GetLastError()
            -- Close handle when iteration completes (defense in depth)
            if self.handle != none:
                _ = kernel32.FindClose(self.handle)
                self.handle = none
            if err == core.ERROR_NO_MORE_FILES:
                return none
            else:
                kernel32.SetLastError(err)
                return fromWin32Error()
    
    -- Skip "." and ".." entries
    if self.find_data.cFileName[0] == 0x2E:  -- '.'
        if self.find_data.cFileName[1] == 0:
            return self.next(dir)  -- Skip "."
        else:
            if self.find_data.cFileName[1] == 0x2E and self.find_data.cFileName[2] == 0:
                return self.next(dir)  -- Skip ".."
    
    -- Convert filename from UTF-16LE to UTF-8
    -- Find null terminator to get actual length
    var name_len int = 0
    while name_len < 260 and self.find_data.cFileName[name_len] != 0:
        name_len += 1
    -- Create a slice from the fixed array
    name_slice := []WCHAR(name_len, 0)
    for 0..name_len |i|:
        name_slice[i] = self.find_data.cFileName[i]
    name := utf16LeToUtf8(name_slice)!
    
    -- Determine file kind from attributes
    kind := fileKindFromAttributes(self.find_data.dwFileAttributes)
    
    return os.DirEntry{
        name: name,
        kind: kind,
    }

--| Map Windows file attributes to FileKind enum.
--| A reparse point (a symbolic link or a junction) is `.sym_link` even when it points to a directory, so
--| `Dir.walk` does not follow it.
fn fileKindFromAttributes(attrs DWORD) -> os.FileKind:
    if (attrs && core.FILE_ATTRIBUTE_REPARSE_POINT) != 0:
        return .sym_link
    if (attrs && core.FILE_ATTRIBUTE_DIRECTORY) != 0:
        return .directory
    return .file

--| Open directory for iteration.
--| On Windows, we store the path for later use in FindFirstFileW.
fn openDirWindows(path str, iterable bool) -> os.Error!os.Dir:
    -- Verify directory exists
    path16 := pathToUtf16Le(path)!
    attrs := kernel32.GetFileAttributesW(path16.ptr)
    
    if attrs == DWORD(4294967295):  -- INVALID_FILE_ATTRIBUTES
        return fromWin32Error()
    
    if (attrs && core.FILE_ATTRIBUTE_DIRECTORY) == 0:
        return error.NotADirectory
    
    -- Return Dir with path stored for iterator
    -- Note: fd is void on Windows, use undef
    return os.Dir{
        fd: undef,
        path: path,
    }

-- File info helper functions
--| Convert Windows file attributes to FileInfo.
fn fileInfoFromWin32Attr(data Ptr[kernel32.WIN32_FILE_ATTRIBUTE_DATA]) -> os.FileInfo:
    size := (as[int] data.nFileSizeHigh << 32) || as[int] data.nFileSizeLow
    is_dir := (as[int] data.dwFileAttributes && as[int] core.FILE_ATTRIBUTE_DIRECTORY) != 0
    kind := if (is_dir) os.FileKind.directory else os.FileKind.file
    mtime_ns := fileTimeToNanos(&data.ftLastWriteTime)
    atime_ns := fileTimeToNanos(&data.ftLastAccessTime)
    ctime_ns := fileTimeToNanos(&data.ftCreationTime)
    return os.FileInfo{
        inode: 0,
        device: 0,
        size: size,
        mode: modeFromAttributes(data.dwFileAttributes),
        kind: kind,
        atime_sec: atime_ns / 1000000000,
        atime_nsec: atime_ns % 1000000000,
        mtime_sec: mtime_ns / 1000000000,
        mtime_nsec: mtime_ns % 1000000000,
        ctime_sec: ctime_ns / 1000000000,
        ctime_nsec: ctime_ns % 1000000000,
    }

--| Returns the permission bits that the attributes stand for: `0o444` for a read-only file and `0o666` for any other.
--| A directory gets `0o111` in addition. Go uses the same bits.
fn modeFromAttributes(attrs DWORD) -> i32:
    var mode i32 = if ((attrs && core.FILE_ATTRIBUTE_READONLY) != 0) 0o444 else 0o666
    if (attrs && core.FILE_ATTRIBUTE_DIRECTORY) != 0:
        mode = mode || 0o111
    return mode

--| Convert Windows FILETIME to nanoseconds since Unix epoch.
fn fileTimeToNanos(ft Ptr[core.FILETIME]) -> int:
    intervals := (as[int] ft.dwHighDateTime << 32) || as[int] ft.dwLowDateTime
    unix_intervals := intervals - 116444736000000000
    return unix_intervals * 100

--| Convert Windows BY_HANDLE_FILE_INFORMATION to FileInfo.
fn fileInfoFromHandle(info Ptr[kernel32.BY_HANDLE_FILE_INFORMATION]) -> os.FileInfo:
    size := (as[int] info.nFileSizeHigh << 32) || as[int] info.nFileSizeLow
    is_dir := (as[int] info.dwFileAttributes && as[int] core.FILE_ATTRIBUTE_DIRECTORY) != 0
    kind := if (is_dir) os.FileKind.directory else os.FileKind.file
    mtime_ns := fileTimeToNanos(&info.ftLastWriteTime)
    atime_ns := fileTimeToNanos(&info.ftLastAccessTime)
    ctime_ns := fileTimeToNanos(&info.ftCreationTime)
    return os.FileInfo{
        inode: (as[int] info.nFileIndexHigh << 32) || as[int] info.nFileIndexLow,
        device: as[int] info.dwVolumeSerialNumber,
        size: size,
        mode: modeFromAttributes(info.dwFileAttributes),
        kind: kind,
        atime_sec: atime_ns / 1000000000,
        atime_nsec: atime_ns % 1000000000,
        mtime_sec: mtime_ns / 1000000000,
        mtime_nsec: mtime_ns % 1000000000,
        ctime_sec: ctime_ns / 1000000000,
        ctime_nsec: ctime_ns % 1000000000,
    }

-- Environment variable functions
--| Returns the value of `key`, or `none` when it is not set. A value that is not valid UTF-16 is `none` too, as
--| `getEnvAllWindows` leaves it out.
fn getEnvWindows(key str) -> ?str:
    key16 := utf8ToUtf16Le(key) !else:
        return none
    while:
        -- The size counts the null at the end, so an empty value has size 1 and only a missing one has 0.
        size := kernel32.GetEnvironmentVariableW(key16.ptr, none, 0)
        if size == 0:
            return none
        if size == 1:
            return ''
        buf := []WCHAR(size, 0)
        len := kernel32.GetEnvironmentVariableW(key16.ptr, buf.ptr, size)
        -- Another thread can change the variable between the calls. Then ask for the size again.
        if len > 0 and len < size:
            return utf16LeToUtf8(buf) !else none

fn getEnvAllWindows() -> ^Map[str, str]:
    env_block := kernel32.GetEnvironmentStringsW()
    if env_block == none:
        return ^Map[str, str]{}
    
    result := ^Map[str, str]{}
    var offset int = 0
    
    while env_block[offset] != 0:
        var str_end int = offset
        while env_block[str_end] != 0:
            str_end += 1
        
        str_len := str_end - offset
        slice := []WCHAR(str_len, 0)
        for 0..str_len |i|:
            slice[i] = env_block[offset + i]
        
        entry := utf16LeToUtf8(slice) !else:
            offset = str_end + 1
            continue
        
        var eq_pos int = 0
        while eq_pos < entry.len() and entry[eq_pos] != '=':
            eq_pos += 1
        
        if eq_pos < entry.len():
            key := entry[0..eq_pos]
            val := entry[(eq_pos + 1)..]
            result.*[key] = val
        
        offset = str_end + 1
    
    _ = kernel32.FreeEnvironmentStringsW(env_block)
    return result

--| Returns the info of the file at `path`. When `path` is a link and `follow` is true, it is the info of what the link
--| points to. Without `follow` it is the info of the link itself, whose kind is then `.sym_link`.
--|
--| The info is read from a handle, which gives the volume and the file index too. The handle asks for no access, so
--| files that others hold open can be opened, and `FILE_FLAG_BACKUP_SEMANTICS` lets it open a directory. For a file
--| that is there but still cannot be opened, the info comes from its attributes, without `inode` and `device`.
fn pathInfo(path str, follow bool) -> os.Error!os.FileInfo:
    path16 := pathToUtf16Le(path)!
    share := core.FILE_SHARE_READ || core.FILE_SHARE_WRITE || core.FILE_SHARE_DELETE
    var flags DWORD = core.FILE_FLAG_BACKUP_SEMANTICS
    if !follow:
        flags = flags || core.FILE_FLAG_OPEN_REPARSE_POINT
    handle := kernel32.CreateFileW(path16.ptr, 0, share, none, core.OPEN_EXISTING, flags, none)
    if as[int] handle != -1:
        info := kernel32.BY_HANDLE_FILE_INFORMATION{
            dwFileAttributes: undef, ftCreationTime: undef,
            ftLastAccessTime: undef, ftLastWriteTime: undef,
            dwVolumeSerialNumber: undef, nFileSizeHigh: undef,
            nFileSizeLow: undef, nNumberOfLinks: undef,
            nFileIndexHigh: undef, nFileIndexLow: undef,
        }
        ok := kernel32.GetFileInformationByHandle(handle, &info)
        _ = kernel32.CloseHandle(handle)
        if ok != FALSE:
            res := fileInfoFromHandle(&info)
            if !follow:
                res.kind = fileKindFromAttributes(info.dwFileAttributes)
            return res
    else:
        code := kernel32.GetLastError()
        if code != core.ERROR_ACCESS_DENIED and code != core.ERROR_SHARING_VIOLATION:
            return from_win32_error(int(code))
    data := kernel32.WIN32_FILE_ATTRIBUTE_DATA{
        dwFileAttributes: undef, ftCreationTime: undef,
        ftLastAccessTime: undef, ftLastWriteTime: undef,
        nFileSizeHigh: undef, nFileSizeLow: undef,
    }
    if kernel32.GetFileAttributesExW(path16.ptr, DWORD(kernel32.GetFileExInfoStandard), &data) == FALSE:
        return fromWin32Error()
    res := fileInfoFromWin32Attr(&data)
    if !follow:
        res.kind = fileKindFromAttributes(data.dwFileAttributes)
    return res

--| Returns the target of the symbolic link or junction at `path`, from its reparse data. The target is the name that
--| the link shows (`PrintName`). When that name is empty, it is the name that the link resolves (`SubstituteName`),
--| without its `\??\`.
fn readLink(path str) -> os.Error!str:
    path16 := pathToUtf16Le(path)!
    share := core.FILE_SHARE_READ || core.FILE_SHARE_WRITE || core.FILE_SHARE_DELETE
    handle := kernel32.CreateFileW(path16.ptr, 0, share, none, core.OPEN_EXISTING,
        core.FILE_FLAG_BACKUP_SEMANTICS || core.FILE_FLAG_OPEN_REPARSE_POINT, none)
    if as[int] handle == -1:
        return fromWin32Error()
    buf := []byte(kernel32.MAXIMUM_REPARSE_DATA_BUFFER_SIZE, 0)
    var got DWORD = 0
    ok := kernel32.DeviceIoControl(handle, kernel32.FSCTL_GET_REPARSE_POINT, none, 0, as[Ptr[void]] buf.ptr,
        DWORD(buf.len()), &got, none)
    if ok == FALSE:
        err := fromWin32Error()
        _ = kernel32.CloseHandle(handle)
        return err
    _ = kernel32.CloseHandle(handle)
    tag := u32At(buf, 0)
    -- The names follow the header. It has 20 bytes for a link, which has `Flags`, and 16 for a junction.
    var names int = 0
    if tag == kernel32.IO_REPARSE_TAG_SYMLINK:
        names = 20
    else tag == kernel32.IO_REPARSE_TAG_MOUNT_POINT:
        names = 16
    else:
        return error.InvalidArgument
    sub_off, sub_len := u16At(buf, 8), u16At(buf, 10)
    print_off, print_len := u16At(buf, 12), u16At(buf, 14)
    if print_len > 0:
        return utf16At(buf, names + print_off, print_len)
    target := utf16At(buf, names + sub_off, sub_len)!
    if target.starts_with('\\??\\UNC\\'):
        return '\\\\' + target[8..]
    if target.starts_with('\\??\\'):
        return target[4..]
    return target

-fn u16At(buf [&]byte, at int) -> int:
    return int(buf[at]) || (int(buf[at + 1]) << 8)

-fn u32At(buf [&]byte, at int) -> DWORD:
    return DWORD(u16At(buf, at) || (u16At(buf, at + 2) << 16))

-- The UTF-8 of `len` bytes of UTF-16 at `at`, which are not followed by a 0.
-fn utf16At(buf [&]byte, at int, len int) -> os.Error!str:
    if at < 0 or len < 0 or at + len > buf.len():
        return error.InvalidArgument
    units := []WCHAR(len / 2 + 1, 0)
    for 0..len / 2 |i|:
        units[i] = WCHAR(u16At(buf, at + i * 2))
    return utf16LeToUtf8(units)

--| Makes `path` a symbolic link to `target`. `target_is_dir` tells whether the target is a directory, because Windows
--| needs to know that when the link is made. For a relative target, the caller checks this from the directory of the
--| link. Each `/` in the target becomes a `\`, because Windows cannot follow the link otherwise.
fn symlink(target str, path str, target_is_dir bool) -> os.Error!void:
    target16 := utf8ToUtf16Le(target.replace('/', '\\'))!
    path16 := pathToUtf16Le(path)!
    var flags DWORD = kernel32.SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE
    if target_is_dir:
        flags = flags || kernel32.SYMBOLIC_LINK_FLAG_DIRECTORY
    if kernel32.CreateSymbolicLinkW(path16.ptr, target16.ptr, flags) == 0:
        code := kernel32.GetLastError()
        -- A directory at `path` is refused as access denied.
        if code == core.ERROR_ACCESS_DENIED and kernel32.GetFileAttributesW(path16.ptr) != DWORD(4294967295):
            return error.AlreadyExists
        return from_win32_error(int(code))

--| Sets or clears the read-only attribute of the file at `path`, or of what a link there points to. The file becomes
--| read-only when `mode` has no owner write bit (`0o200`), as in Go. The other bits have no meaning on Windows.
fn setMode(path str, mode int) -> os.Error!void:
    path16 := pathToUtf16Le(path)!
    share := core.FILE_SHARE_READ || core.FILE_SHARE_WRITE || core.FILE_SHARE_DELETE
    -- A handle follows a link, where `SetFileAttributesW` would change the link itself.
    handle := kernel32.CreateFileW(path16.ptr, kernel32.FILE_READ_ATTRIBUTES || kernel32.FILE_WRITE_ATTRIBUTES, share, none,
        core.OPEN_EXISTING, core.FILE_FLAG_BACKUP_SEMANTICS, none)
    if as[int] handle == -1:
        return fromWin32Error()
    info := kernel32.BY_HANDLE_FILE_INFORMATION{
        dwFileAttributes: undef, ftCreationTime: undef,
        ftLastAccessTime: undef, ftLastWriteTime: undef,
        dwVolumeSerialNumber: undef, nFileSizeHigh: undef,
        nFileSizeLow: undef, nNumberOfLinks: undef,
        nFileIndexHigh: undef, nFileIndexLow: undef,
    }
    if kernel32.GetFileInformationByHandle(handle, &info) == FALSE:
        err := fromWin32Error()
        _ = kernel32.CloseHandle(handle)
        return err
    attrs := info.dwFileAttributes
    var next DWORD = attrs && ~core.FILE_ATTRIBUTE_READONLY
    if (mode && 0o200) == 0:
        next = attrs || core.FILE_ATTRIBUTE_READONLY
    if next != attrs:
        -- An attribute of 0 means "unchanged" here: a file that had only `READONLY` gets `NORMAL`.
        if next == 0:
            next = core.FILE_ATTRIBUTE_NORMAL
        basic := kernel32.FILE_BASIC_INFO{CreationTime: 0, LastAccessTime: 0, LastWriteTime: 0, ChangeTime: 0,
            FileAttributes: next, _pad: 0}
        if kernel32.SetFileInformationByHandle(handle, kernel32.FileBasicInfo, as[Ptr[void]] *basic, 40) == FALSE:
            err := fromWin32Error()
            _ = kernel32.CloseHandle(handle)
            return err
    _ = kernel32.CloseHandle(handle)

--| Clears the read-only attribute of `path` after Windows refused to remove it, and returns the attributes that it had
--| before. `code` is the error of the refused remove.
--|
--| The result is `none` when the refusal has another reason: `code` is not `ERROR_ACCESS_DENIED`, or the file was not
--| read-only. It is also `none` when the attribute cannot be cleared.
--|
--| Go's `os.Remove` does the same, because POSIX lets a read-only file be removed.
fn clearReadOnly(path16 []WCHAR, code DWORD) -> ?DWORD:
    if code != core.ERROR_ACCESS_DENIED:
        return none
    attrs := kernel32.GetFileAttributesW(path16.ptr)
    if attrs == DWORD(4294967295) or (attrs && core.FILE_ATTRIBUTE_READONLY) == 0:
        return none
    if kernel32.SetFileAttributesW(path16.ptr, attrs && ~core.FILE_ATTRIBUTE_READONLY) == FALSE:
        return none
    return attrs
