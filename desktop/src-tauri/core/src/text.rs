//! Turning bytes from other programs into text without ever giving up.

use std::io::{self, Read};

/// A line without a newline is cut here, so a runaway program cannot exhaust memory.
const MAX_LINE: usize = 64 * 1024;

/// Reads `source` to the end and calls `on_line` for every line, whatever its encoding.
pub fn for_each_line(mut source: impl Read, mut on_line: impl FnMut(String)) {
    let mut pending: Vec<u8> = Vec::new();
    let mut chunk = [0u8; 8192];
    loop {
        let read = match source.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => n,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        };
        for part in chunk[..read].split_inclusive(|b| *b == b'\n') {
            pending.extend_from_slice(part);
            if part.ends_with(b"\n") || pending.len() >= MAX_LINE {
                on_line(decode_line(&pending));
                pending.clear();
            }
        }
    }
    if !pending.is_empty() {
        on_line(decode_line(&pending));
    }
}

/// Decodes one line for display: invalid UTF-8 is replaced, not dropped.
///
/// NUL bytes go (some Windows tools print UTF-16), colour codes go, and of a progress line that
/// redraws itself with carriage returns only the last state is kept.
pub fn decode_line(bytes: &[u8]) -> String {
    let bytes: Vec<u8> = bytes.iter().copied().filter(|b| *b != 0).collect();
    let text = String::from_utf8_lossy(&bytes);
    let text = text
        .trim_start_matches('\u{feff}')
        .trim_end_matches(['\r', '\n']);
    let last = text
        .rsplit('\r')
        .find(|s| !s.trim().is_empty())
        .unwrap_or("");
    strip_control(last)
}

fn strip_control(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\u{1b}' {
            match chars.peek() {
                // CSI: ends with a byte in @..~
                Some('[') => {
                    chars.next();
                    for c in chars.by_ref() {
                        if ('@'..='~').contains(&c) {
                            break;
                        }
                    }
                }
                // OSC: ends with BEL or ESC \
                Some(']') => {
                    chars.next();
                    while let Some(c) = chars.next() {
                        if c == '\u{7}' {
                            break;
                        }
                        if c == '\u{1b}' {
                            chars.next();
                            break;
                        }
                    }
                }
                _ => {
                    chars.next();
                }
            }
        } else if c == '\t' || !c.is_control() {
            out.push(c);
        }
    }
    out
}

/// Decodes a file someone else wrote, such as a shared setup. Windows PowerShell writes UTF-16.
pub fn decode_file(bytes: &[u8]) -> crate::Result<String> {
    let utf16 = |units: Vec<u16>| {
        String::from_utf16(&units).map_err(|_| "The file is not valid UTF-16.".to_string())
    };
    match bytes {
        [0xff, 0xfe, rest @ ..] => utf16(
            rest.as_chunks()
                .0
                .iter()
                .map(|c| u16::from_le_bytes(*c))
                .collect(),
        ),
        [0xfe, 0xff, rest @ ..] => utf16(
            rest.as_chunks()
                .0
                .iter()
                .map(|c| u16::from_be_bytes(*c))
                .collect(),
        ),
        _ => decode_utf8(bytes),
    }
}

/// Strict UTF-8, with an optional byte order mark removed.
pub fn decode_utf8(bytes: &[u8]) -> crate::Result<String> {
    let bytes = bytes.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(bytes);
    std::str::from_utf8(bytes)
        .map(str::to_string)
        .map_err(|_| "The file is not UTF-8 text.".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lines(bytes: &[u8]) -> Vec<String> {
        let mut out = Vec::new();
        for_each_line(bytes, |l| out.push(l));
        out
    }

    #[test]
    fn keeps_reading_after_invalid_utf8() {
        assert_eq!(
            lines(b"one\r\nbad \xe9\xff byte\nthree"),
            ["one", "bad \u{fffd}\u{fffd} byte", "three"]
        );
    }

    #[test]
    fn splits_multibyte_characters_across_reads() {
        struct OneByte(Vec<u8>, usize);
        impl Read for OneByte {
            fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
                if self.1 == self.0.len() {
                    return Ok(0);
                }
                buf[0] = self.0[self.1];
                self.1 += 1;
                Ok(1)
            }
        }
        let mut out = Vec::new();
        for_each_line(OneByte("h\u{e9}llo \u{2713}\nx".into(), 0), |l| out.push(l));
        assert_eq!(out, ["h\u{e9}llo \u{2713}", "x"]);
    }

    #[test]
    fn cleans_terminal_output() {
        assert_eq!(decode_line(b"\x1b[32mok\x1b[0m\n"), "ok");
        assert_eq!(decode_line(b"10%\r50%\r100%\r\n"), "100%");
        assert_eq!(decode_line(b"\x1b]0;title\x07done"), "done");
        assert_eq!(decode_line(b"U\0b\0u\0n\0t\0u\0\r\0\n"), "Ubuntu");
    }

    #[test]
    fn cuts_endless_lines() {
        let out = lines(&vec![b'a'; MAX_LINE * 2 + 5]);
        assert!(out.len() >= 2);
        assert_eq!(out.iter().map(String::len).sum::<usize>(), MAX_LINE * 2 + 5);
    }

    #[test]
    fn decodes_shared_files() {
        assert_eq!(decode_file(b"\xef\xbb\xbf{}").unwrap(), "{}");
        assert_eq!(decode_file(b"\xff\xfe{\0}\0").unwrap(), "{}");
        assert_eq!(decode_file(b"\xfe\xff\0{\0}").unwrap(), "{}");
        assert!(decode_file(b"\xe9").is_err());
    }
}
