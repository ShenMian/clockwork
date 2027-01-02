//! Parser and writer for the Clockwork Level Format (CWL).

use std::fs;
use std::path::Path;

use thiserror::Error;

use crate::board::{
    CELL_CRATE, CELL_EMPTY, CELL_WALL, DefaultFace, Level, is_pipe_value, is_pusher_value,
    pipe_value, pusher_dir, pusher_value,
};
use crate::notation::{Move, Solution};
use crate::topology::{Dir, FACE_COUNT, Face, cell_index, index_to_coord, step};

/// Maximum board size accepted by the parser.
pub const MAX_SIZE: usize = 64;

/// Errors produced while parsing or writing CWL.
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum CwlError {
    /// Invalid or unsupported CWL content.
    #[error("{0}")]
    Invalid(String),
    /// File I/O error.
    #[error("I/O error: {0}")]
    Io(String),
}

impl CwlError {
    fn invalid(message: impl Into<String>) -> Self {
        CwlError::Invalid(message.into())
    }
}

#[derive(Clone, Debug)]
enum TomlValue {
    Str(String),
    Array(Vec<String>),
    Int(i64),
    Bool(bool),
    Raw(String),
}

impl TomlValue {
    fn from_scalar(value: &str) -> Self {
        let len = value.len();
        if len >= 2 && value.starts_with('"') && value.ends_with('"') {
            return TomlValue::Str(value[1..len - 1].to_owned());
        }
        if value.starts_with('[') && value.ends_with(']') {
            let inner = value[1..len - 1].trim();
            let mut array = Vec::new();
            if !inner.is_empty() {
                let mut parts = Vec::new();
                let mut current = String::new();
                let mut in_quotes = false;
                let mut escaped = false;
                for ch in inner.chars() {
                    if escaped {
                        current.push(ch);
                        escaped = false;
                        continue;
                    }
                    match ch {
                        '\\' if in_quotes => {
                            current.push(ch);
                            escaped = true;
                        }
                        '"' => {
                            in_quotes = !in_quotes;
                            current.push(ch);
                        }
                        ',' if !in_quotes => {
                            parts.push(std::mem::take(&mut current));
                        }
                        _ => current.push(ch),
                    }
                }
                parts.push(current);
                for part in parts {
                    let mut item = part.trim();
                    if item.len() >= 2 && item.starts_with('"') && item.ends_with('"') {
                        item = &item[1..item.len() - 1];
                    }
                    if !item.is_empty() {
                        array.push(item.to_owned());
                    }
                }
            }
            return TomlValue::Array(array);
        }
        if value == "true" {
            return TomlValue::Bool(true);
        }
        if value == "false" {
            return TomlValue::Bool(false);
        }
        if let Ok(int) = value.parse::<i64>() {
            return TomlValue::Int(int);
        }
        TomlValue::Raw(value.to_owned())
    }

    fn as_string(&self) -> String {
        match self {
            TomlValue::Str(s) | TomlValue::Raw(s) => s.clone(),
            TomlValue::Int(i) => i.to_string(),
            TomlValue::Bool(b) => b.to_string(),
            TomlValue::Array(items) => items.join(","),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Section {
    Top,
    Faces,
    Other,
}

#[derive(Clone, Debug, Default)]
struct RawBlock {
    fields: Vec<(String, TomlValue)>,
    faces: Vec<(String, String)>,
}

impl RawBlock {
    fn is_empty(&self) -> bool {
        self.fields.is_empty() && self.faces.is_empty()
    }

    fn get(&self, key: &str) -> Option<&TomlValue> {
        self.fields
            .iter()
            .rev()
            .find(|(name, _)| name == key)
            .map(|(_, value)| value)
    }

    fn get_string(&self, key: &str) -> Option<String> {
        self.get(key).map(TomlValue::as_string)
    }

    fn get_int(&self, key: &str) -> Option<i64> {
        match self.get(key) {
            Some(TomlValue::Int(value)) => Some(*value),
            Some(TomlValue::Str(value)) | Some(TomlValue::Raw(value)) => value.trim().parse().ok(),
            _ => None,
        }
    }

    fn get_array(&self, key: &str) -> Option<&[String]> {
        match self.get(key) {
            Some(TomlValue::Array(items)) => Some(items.as_slice()),
            _ => None,
        }
    }
}

fn strip_cr(line: &str) -> &str {
    line.strip_suffix('\r').unwrap_or(line)
}

fn strip_inline_comment(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut in_quotes = false;
    for (idx, &byte) in bytes.iter().enumerate() {
        if byte == b'"' && (idx == 0 || bytes[idx - 1] != b'\\') {
            in_quotes = !in_quotes;
        } else if byte == b'#' && !in_quotes {
            return value[..idx].trim().to_owned();
        }
    }
    value.trim().to_owned()
}

fn push_ml_part(out: &mut String, first: &mut bool, part: &str) {
    if !*first {
        out.push('\n');
    }
    out.push_str(part);
    *first = false;
}

fn parse_raw_blocks(text: &str, is_pack: bool) -> Vec<RawBlock> {
    let lines: Vec<&str> = text.split('\n').collect();
    let mut blocks = Vec::new();
    let mut current: Option<RawBlock> = if is_pack {
        None
    } else {
        Some(RawBlock::default())
    };
    let mut section = Section::Top;
    let mut has_started = !is_pack;
    let mut i = 0usize;
    let n = lines.len();
    while i < n {
        let raw_line = strip_cr(lines[i]);
        let trimmed = raw_line.trim();
        i += 1;

        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if trimmed == "[[levels]]" {
            if has_started
                && let Some(block) = current.take()
                && !block.is_empty()
            {
                blocks.push(block);
            }
            current = Some(RawBlock::default());
            section = Section::Top;
            has_started = true;
            continue;
        }
        if !has_started {
            continue;
        }
        if trimmed == "[faces]" || trimmed == "[levels.faces]" {
            section = Section::Faces;
            continue;
        }
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            section = Section::Other;
            continue;
        }
        let Some(eq_pos) = trimmed.find('=') else {
            continue;
        };
        let key = trimmed[..eq_pos].trim().to_owned();
        let val_str = trimmed[eq_pos + 1..].trim();

        let parsed = if let Some(after_open) = val_str.strip_prefix("\"\"\"") {
            let parsed_val;
            if let Some(close_pos) = after_open.find("\"\"\"") {
                parsed_val = after_open[..close_pos].to_owned();
            } else {
                let mut joined = String::new();
                let mut first = true;
                if !after_open.is_empty() {
                    push_ml_part(&mut joined, &mut first, after_open);
                }
                while i < n {
                    let next_line = strip_cr(lines[i]);
                    i += 1;
                    if let Some(end_pos) = next_line.find("\"\"\"") {
                        let before_close = &next_line[..end_pos];
                        if !before_close.is_empty() {
                            push_ml_part(&mut joined, &mut first, before_close);
                        }
                        break;
                    }
                    push_ml_part(&mut joined, &mut first, next_line);
                }
                parsed_val = joined;
            }
            TomlValue::Str(parsed_val)
        } else {
            TomlValue::from_scalar(&strip_inline_comment(val_str))
        };

        if let Some(block) = current.as_mut() {
            match section {
                Section::Faces => block.faces.push((key, parsed.as_string())),
                Section::Top => block.fields.push((key, parsed)),
                Section::Other => {}
            }
        }
    }
    if has_started
        && let Some(block) = current.take()
        && !block.is_empty()
    {
        blocks.push(block);
    }
    blocks
}

fn decode_symbol(ch: char) -> Option<(u8, u8)> {
    match ch {
        '_' => Some((0, CELL_EMPTY)),
        '.' => Some((1, CELL_EMPTY)),
        '#' => Some((0, CELL_WALL)),
        '$' => Some((0, CELL_CRATE)),
        '*' => Some((1, CELL_CRATE)),
        'u' => Some((0, pusher_value(Dir::U))),
        'r' => Some((0, pusher_value(Dir::R))),
        'd' => Some((0, pusher_value(Dir::D))),
        'l' => Some((0, pusher_value(Dir::L))),
        'U' => Some((1, pusher_value(Dir::U))),
        'R' => Some((1, pusher_value(Dir::R))),
        'D' => Some((1, pusher_value(Dir::D))),
        'L' => Some((1, pusher_value(Dir::L))),
        _ => None,
    }
}

fn extract_grid_tokens(line: &str) -> String {
    let mut out = String::new();
    for ch in line.chars() {
        if ch == ' ' || ch == '\t' || ch == '|' {
            continue;
        }
        out.push(ch);
    }
    out
}

fn parse_single_face(
    face: Face,
    grid_text: &str,
    size: usize,
    cells: &mut [u8],
    dest: &mut [u8],
) -> Result<(), CwlError> {
    let mut rows = Vec::new();
    for line in grid_text.split('\n') {
        let tokens = extract_grid_tokens(line.trim());
        if tokens.is_empty() {
            continue;
        }
        rows.push(tokens);
    }
    if rows.len() != size {
        return Err(CwlError::invalid(format!(
            "Face {} expected {} rows, got {}",
            face.name(),
            size,
            rows.len()
        )));
    }
    for (r, row) in rows.iter().enumerate() {
        let chars: Vec<char> = row.chars().collect();
        if chars.len() != size {
            return Err(CwlError::invalid(format!(
                "Face {} row {} expected {} cols, got {}",
                face.name(),
                r + 1,
                size,
                chars.len()
            )));
        }
        for (c, &ch) in chars.iter().enumerate() {
            let Some((is_dest, cell)) = decode_symbol(ch) else {
                return Err(CwlError::invalid(format!(
                    "Invalid symbol '{}' at {}({},{})",
                    ch,
                    face.name(),
                    r + 1,
                    c + 1
                )));
            };
            let index = cell_index(face, r, c, size);
            dest[index] = is_dest;
            cells[index] = cell;
        }
    }
    Ok(())
}

fn write_decoded(
    face: Face,
    row: usize,
    col: usize,
    ch: char,
    size: usize,
    cells: &mut [u8],
    dest: &mut [u8],
) -> Result<(), CwlError> {
    let Some((is_dest, cell)) = decode_symbol(ch) else {
        return Err(CwlError::invalid(format!(
            "Invalid symbol '{}' at {}({},{})",
            ch,
            face.name(),
            row + 1,
            col + 1
        )));
    };
    let index = cell_index(face, row, col, size);
    dest[index] = is_dest;
    cells[index] = cell;
    Ok(())
}

fn parse_net_grid(
    net_text: &str,
    size: usize,
    cells: &mut [u8],
    dest: &mut [u8],
) -> Result<(), CwlError> {
    let mut data_lines = Vec::new();
    for raw in net_text.split('\n') {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.starts_with('[') {
            continue;
        }
        data_lines.push(extract_grid_tokens(trimmed));
    }
    if data_lines.len() != size * 3 {
        return Err(CwlError::invalid(format!(
            "Net expected {} grid rows, got {}",
            size * 3,
            data_lines.len()
        )));
    }

    // Top band: U.
    for (r, line) in data_lines[..size].iter().enumerate() {
        let chars: Vec<char> = line.chars().collect();
        if chars.len() != size {
            return Err(CwlError::invalid(format!(
                "Net U row {} expected {} cols, got {}",
                r + 1,
                size,
                chars.len()
            )));
        }
        for (c, &ch) in chars.iter().enumerate() {
            write_decoded(Face::U, r, c, ch, size, cells, dest)?;
        }
    }

    // Middle band: L, F, R, B.
    let mid_faces = [Face::L, Face::F, Face::R, Face::B];
    for (r, line) in data_lines[size..size * 2].iter().enumerate() {
        let chars: Vec<char> = line.chars().collect();
        if chars.len() != size * 4 {
            return Err(CwlError::invalid(format!(
                "Net middle row {} expected {} cols, got {}",
                r + 1,
                size * 4,
                chars.len()
            )));
        }
        for (fi, &face) in mid_faces.iter().enumerate() {
            for c in 0..size {
                let ch = chars[fi * size + c];
                write_decoded(face, r, c, ch, size, cells, dest)?;
            }
        }
    }

    // Bottom band: D.
    for (r, line) in data_lines[size * 2..].iter().enumerate() {
        let chars: Vec<char> = line.chars().collect();
        if chars.len() != size {
            return Err(CwlError::invalid(format!(
                "Net D row {} expected {} cols, got {}",
                r + 1,
                size,
                chars.len()
            )));
        }
        for (c, &ch) in chars.iter().enumerate() {
            write_decoded(Face::D, r, c, ch, size, cells, dest)?;
        }
    }
    Ok(())
}

fn apply_initial_extensions(
    extended: &[String],
    size: usize,
    cells: &mut [u8],
) -> Result<(), CwlError> {
    for entry in extended {
        let Some(colon) = entry.find(':') else {
            return Err(CwlError::invalid(format!(
                "Invalid extended entry (missing ':'): {entry}"
            )));
        };
        let coord_str = entry[..colon].trim();
        let len_str = entry[colon + 1..].trim();
        let Ok(ext_len_i) = len_str.parse::<i64>() else {
            return Err(CwlError::invalid(format!(
                "Invalid extended length: {entry}"
            )));
        };
        if ext_len_i <= 0 {
            return Err(CwlError::invalid(format!(
                "Extended length must be > 0: {entry}"
            )));
        }
        let ext_len = ext_len_i as usize;
        let Ok(coord) = Move::parse(coord_str, size) else {
            return Err(CwlError::invalid(format!(
                "Invalid extended coordinate: {entry}"
            )));
        };
        let start_index = cell_index(coord.face, coord.row, coord.col, size);
        let start_val = cells[start_index];
        if !is_pusher_value(start_val) {
            return Err(CwlError::invalid(format!(
                "Extended entry {entry} does not point to a pusher"
            )));
        }
        let mut cf = coord.face;
        let mut cr = coord.row;
        let mut cc = coord.col;
        let mut cd = pusher_dir(start_val);
        for _ in 0..ext_len {
            let next = step(cf, cr, cc, cd, size);
            cf = next.face;
            cr = next.row;
            cc = next.col;
            cd = next.dir;
            if cf == coord.face && cr == coord.row && cc == coord.col {
                return Err(CwlError::invalid(format!(
                    "Extended entry {entry} collides with its own base"
                )));
            }
            let p_index = cell_index(cf, cr, cc, size);
            if cells[p_index] != CELL_EMPTY {
                let occupied = Move::new(cf, cr, cc).format(size);
                return Err(CwlError::invalid(format!(
                    "Extended entry {entry} collides with occupied cell at {occupied}"
                )));
            }
            cells[p_index] = pipe_value(cd);
        }
    }
    Ok(())
}

fn build_level(block: &RawBlock) -> Result<Level, CwlError> {
    let format = block
        .get_string("format")
        .unwrap_or_else(|| "cwl/1".to_owned());
    if format != "cwl/1" {
        return Err(CwlError::invalid(format!(
            "Unsupported CWL format: {format}"
        )));
    }

    let size_i = block.get_int("size").unwrap_or(4);
    if size_i <= 0 || size_i as usize > MAX_SIZE {
        return Err(CwlError::invalid(format!("Invalid board size: {size_i}")));
    }
    let size = size_i as usize;
    let par_i = block.get_int("par").unwrap_or(0);
    if par_i < 0 {
        return Err(CwlError::invalid(format!("Invalid par: {par_i}")));
    }
    let par = par_i as u32;

    let default_face_str = block
        .get_string("default_face")
        .unwrap_or_else(|| "wall".to_owned())
        .to_lowercase();
    let default_face = if default_face_str == "empty" {
        DefaultFace::Empty
    } else {
        DefaultFace::Wall
    };
    let default_cell = if default_face == DefaultFace::Empty {
        CELL_EMPTY
    } else {
        CELL_WALL
    };

    let extended: Vec<String> = block
        .get_array("extended")
        .map(|items| items.to_vec())
        .unwrap_or_default();
    let solution_str = block.get_string("solution").unwrap_or_default();

    let total_cells = FACE_COUNT * size * size;
    let mut cells = vec![default_cell; total_cells];
    let mut dest = vec![0u8; total_cells];

    if let Some(net) = block.get_string("net") {
        parse_net_grid(&net, size, &mut cells, &mut dest)?;
    } else {
        for (face_key, grid_text) in &block.faces {
            let Some(face) = Face::from_name(face_key) else {
                return Err(CwlError::invalid(format!("Unknown face name: {face_key}")));
            };
            parse_single_face(face, grid_text, size, &mut cells, &mut dest)?;
        }
    }

    apply_initial_extensions(&extended, size, &mut cells)?;

    let dest_count = dest.iter().filter(|&&d| d != 0).count();
    let crate_count = cells.iter().filter(|&&c| c == CELL_CRATE).count();
    if dest_count != crate_count {
        return Err(CwlError::invalid(format!(
            "Target count ({dest_count}) != crate count ({crate_count})"
        )));
    }

    Ok(Level {
        id: block.get_string("id").unwrap_or_default(),
        title: block.get_string("title").unwrap_or_default(),
        pack: block.get_string("pack").unwrap_or_default(),
        difficulty: block.get_string("difficulty").unwrap_or_default(),
        size,
        par,
        default_face,
        extended,
        solution: Solution::parse_lossy(&solution_str, size),
        cells,
        dest,
    })
}

/// Parses a single-level CWL document.
///
/// # Errors
///
/// Returns [`CwlError`] if the document is empty or invalid.
pub fn parse_level(text: &str) -> Result<Level, CwlError> {
    let blocks = parse_raw_blocks(text, false);
    let Some(block) = blocks.first() else {
        return Err(CwlError::invalid("Empty CWL document"));
    };
    build_level(block)
}

/// Parses a multi-level `[[levels]]` CWL pack string.
///
/// # Errors
///
/// Returns [`CwlError`] if any level is invalid.
pub fn parse_pack(text: &str) -> Result<Vec<Level>, CwlError> {
    let blocks = parse_raw_blocks(text, true);
    let mut levels = Vec::with_capacity(blocks.len());
    for block in &blocks {
        levels.push(build_level(block)?);
    }
    Ok(levels)
}

/// Parses every `[[levels]]` block, returning an error for each invalid level
/// without aborting the rest of the pack.
#[must_use]
pub fn parse_pack_entries(text: &str) -> Vec<Result<Level, CwlError>> {
    parse_raw_blocks(text, true)
        .iter()
        .map(build_level)
        .collect()
}

/// Loads and parses all levels in a `.cwl` pack file.
///
/// # Errors
///
/// Returns [`CwlError`] on I/O or parse failure.
pub fn load_pack_file(path: impl AsRef<Path>) -> Result<Vec<Level>, CwlError> {
    let path = path.as_ref();
    let text = fs::read_to_string(path)
        .map_err(|err| CwlError::Io(format!("{}: {err}", path.display())))?;
    parse_pack(&text)
}

fn extract_pack_block(text: &str, level_index: usize) -> Option<String> {
    let mut current_idx = 0usize;
    let mut collecting = false;
    let mut block_lines: Vec<&str> = Vec::new();
    let mut in_multiline = false;
    for line in text.split('\n') {
        if !in_multiline && line.trim() == "[[levels]]" {
            if collecting {
                break;
            }
            current_idx += 1;
            if current_idx == level_index {
                collecting = true;
                block_lines.push(line);
            }
            continue;
        }
        if collecting {
            block_lines.push(line);
        }
        let triple_count = line.matches("\"\"\"").count();
        if triple_count % 2 == 1 {
            in_multiline = !in_multiline;
        }
    }
    if block_lines.is_empty() {
        None
    } else {
        Some(block_lines.join("\n"))
    }
}

/// Parses only the 1-based `level_index` entry from pack text.
///
/// # Errors
///
/// Returns [`CwlError`] if the index is invalid, the level is missing, or its
/// content is invalid.
pub fn parse_level_from_pack_text(text: &str, level_index: usize) -> Result<Level, CwlError> {
    if level_index < 1 {
        return Err(CwlError::invalid(format!(
            "level_index must be >= 1, got {level_index}"
        )));
    }
    let block_text = extract_pack_block(text, level_index)
        .ok_or_else(|| CwlError::invalid(format!("Level #{level_index} not found in pack")))?;
    let blocks = parse_raw_blocks(&block_text, true);
    let Some(block) = blocks.first() else {
        return Err(CwlError::invalid(format!(
            "Failed to parse level #{level_index}"
        )));
    };
    build_level(block)
}

/// Streams a pack file and parses only the 1-based `level_index` entry.
///
/// # Errors
///
/// Returns [`CwlError`] on I/O error, missing level, or invalid content.
pub fn load_level_from_pack(path: impl AsRef<Path>, level_index: usize) -> Result<Level, CwlError> {
    if level_index < 1 {
        return Err(CwlError::invalid(format!(
            "level_index must be >= 1, got {level_index}"
        )));
    }
    let path = path.as_ref();
    let text = fs::read_to_string(path)
        .map_err(|err| CwlError::Io(format!("{}: {err}", path.display())))?;
    let block_text = extract_pack_block(&text, level_index).ok_or_else(|| {
        CwlError::invalid(format!(
            "Level #{level_index} not found in {}",
            path.display()
        ))
    })?;
    let blocks = parse_raw_blocks(&block_text, true);
    let Some(block) = blocks.first() else {
        return Err(CwlError::invalid(format!(
            "Failed to parse level #{level_index} in {}",
            path.display()
        )));
    };
    build_level(block)
}

/// Lightweight preview metadata for one level in a CWL pack.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PackPreview {
    /// Optional level identifier.
    pub id: String,
    /// Optional level title.
    pub title: String,
    /// Optional pack name.
    pub pack: String,
    /// Optional difficulty label.
    pub difficulty: String,
    /// Board edge length.
    pub size: u32,
    /// Par move count.
    pub par: u32,
    /// Concatenated `U`, `F`, and `R` face symbols without whitespace.
    pub grid: String,
    /// UTF-8 byte offset of the level's `[[levels]]` marker in the source text.
    pub byte_offset: u64,
}

fn unquote_toml_str(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(inner) = trimmed.strip_prefix('"').and_then(|s| s.strip_suffix('"')) {
        inner.to_owned()
    } else {
        trimmed.to_owned()
    }
}

/// Extracts lightweight preview metadata from pack text.
///
/// # Errors
///
/// Currently returns [`CwlError::Invalid`] only for malformed internal state.
pub fn parse_pack_previews_text(text: &str) -> Result<Vec<PackPreview>, CwlError> {
    let lines: Vec<&str> = text.split('\n').collect();
    let mut results = Vec::new();
    let mut i = 0usize;
    let n = lines.len();
    let mut byte_pos: u64 = 0;
    let mut in_level = false;
    let mut level_offset: u64 = 0;
    let mut id = String::new();
    let mut title = String::new();
    let mut pack = String::new();
    let mut difficulty = String::new();
    let mut par = 0u32;
    let mut default_ch = '#';
    let mut size = 4usize;
    let mut face_u = String::new();
    let mut face_f = String::new();
    let mut face_r = String::new();

    #[allow(clippy::too_many_arguments)]
    let finalize = |results: &mut Vec<PackPreview>,
                    id: &str,
                    title: &str,
                    pack: &str,
                    difficulty: &str,
                    par: u32,
                    default_ch: char,
                    size: usize,
                    byte_offset: u64,
                    face_u: &str,
                    face_f: &str,
                    face_r: &str| {
        let cell_count = size * size;
        let pad: String = std::iter::repeat_n(default_ch, cell_count).collect();
        let pick = |face: &str| -> String {
            if face.chars().count() == cell_count {
                face.to_owned()
            } else {
                pad.clone()
            }
        };
        let mut grid = pick(face_u);
        grid.push_str(&pick(face_f));
        grid.push_str(&pick(face_r));
        results.push(PackPreview {
            id: id.to_owned(),
            title: title.to_owned(),
            pack: pack.to_owned(),
            difficulty: difficulty.to_owned(),
            size: size as u32,
            par,
            grid,
            byte_offset,
        });
    };

    while i < n {
        let raw_line = lines[i];
        let line_offset = byte_pos;
        byte_pos += raw_line.len() as u64 + 1;
        let trimmed = strip_cr(raw_line).trim();
        i += 1;
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if trimmed == "[[levels]]" {
            if in_level {
                finalize(
                    &mut results,
                    &id,
                    &title,
                    &pack,
                    &difficulty,
                    par,
                    default_ch,
                    size,
                    level_offset,
                    &face_u,
                    &face_f,
                    &face_r,
                );
            }
            in_level = true;
            level_offset = line_offset;
            id.clear();
            title.clear();
            pack.clear();
            difficulty.clear();
            par = 0;
            default_ch = '#';
            size = 4;
            face_u.clear();
            face_f.clear();
            face_r.clear();
            continue;
        }
        if !in_level {
            continue;
        }
        if let Some((key, value)) = trimmed.split_once('=') {
            let key = key.trim();
            match key {
                "id" => id = unquote_toml_str(value),
                "title" => title = unquote_toml_str(value),
                "pack" => pack = unquote_toml_str(value),
                "difficulty" => difficulty = unquote_toml_str(value),
                "par" => par = value.trim().parse().unwrap_or(0),
                "default_face" => {
                    let v = value.trim().to_lowercase();
                    default_ch = if v.contains("empty") { '_' } else { '#' };
                }
                "size" => {
                    if let Ok(parsed) = value.trim().parse::<usize>()
                        && parsed > 0
                        && parsed <= MAX_SIZE
                    {
                        size = parsed;
                    }
                }
                "U" | "F" | "R" if value.trim().starts_with("\"\"\"") => {
                    let face_key = key.chars().next().unwrap_or('U');
                    let mut acc = String::new();
                    while i < n {
                        let ml_raw = lines[i];
                        byte_pos += ml_raw.len() as u64 + 1;
                        let ml = strip_cr(ml_raw).trim();
                        i += 1;
                        if ml == "\"\"\"" {
                            break;
                        }
                        for ch in ml.chars() {
                            if ch != ' ' && ch != '\t' {
                                acc.push(ch);
                            }
                        }
                    }
                    match face_key {
                        'U' => face_u = acc,
                        'F' => face_f = acc,
                        _ => face_r = acc,
                    }
                }
                _ => {}
            }
        }
    }
    if in_level {
        finalize(
            &mut results,
            &id,
            &title,
            &pack,
            &difficulty,
            par,
            default_ch,
            size,
            level_offset,
            &face_u,
            &face_f,
            &face_r,
        );
    }
    Ok(results)
}

/// Streams a pack file and extracts lightweight preview metadata.
///
/// # Errors
///
/// Returns [`CwlError::Io`] if the file cannot be read.
pub fn load_pack_previews(path: impl AsRef<Path>) -> Result<Vec<PackPreview>, CwlError> {
    let path = path.as_ref();
    let text = fs::read_to_string(path)
        .map_err(|err| CwlError::Io(format!("{}: {err}", path.display())))?;
    parse_pack_previews_text(&text)
}

fn symbol_for(cell: u8, is_dest: bool) -> Result<char, CwlError> {
    if cell == CELL_WALL {
        return Ok('#');
    }
    if cell == CELL_EMPTY {
        return Ok(if is_dest { '.' } else { '_' });
    }
    if cell == CELL_CRATE {
        return Ok(if is_dest { '*' } else { '$' });
    }
    if is_pusher_value(cell) {
        let ch = pusher_dir(cell).code();
        return Ok(if is_dest { ch.to_ascii_uppercase() } else { ch });
    }
    Err(CwlError::invalid(format!(
        "cannot serialize cell value {cell} as a face symbol"
    )))
}

fn reconstruct_extended(level: &Level, symbol_cells: &mut [u8]) -> Result<Vec<String>, CwlError> {
    let size = level.size;
    let cells = &level.cells;
    let total = cells.len();
    let mut consumed = vec![false; total];
    let mut extended = Vec::new();
    let max_steps = size * 4;
    for index in 0..total {
        if !is_pusher_value(cells[index]) {
            continue;
        }
        let start = index;
        let (mut cf, mut cr, mut cc) = index_to_coord(start, size);
        let mut cd = pusher_dir(cells[start]);
        let mut count = 0usize;
        for _ in 0..max_steps {
            let next = step(cf, cr, cc, cd, size);
            cf = next.face;
            cr = next.row;
            cc = next.col;
            cd = next.dir;
            let next_index = cell_index(cf, cr, cc, size);
            if next_index == start {
                break;
            }
            if cells[next_index] == pipe_value(cd) && !consumed[next_index] {
                consumed[next_index] = true;
                count += 1;
            } else {
                break;
            }
        }
        if count > 0 {
            let (face, row, col) = index_to_coord(start, size);
            let coord = Move::new(face, row, col).format(size);
            extended.push(format!("{coord}:{count}"));
        }
    }
    for index in 0..total {
        if is_pipe_value(cells[index]) {
            if !consumed[index] {
                return Err(CwlError::invalid(
                    "cannot serialize stray pipe cells".to_owned(),
                ));
            }
            symbol_cells[index] = CELL_EMPTY;
        }
    }
    Ok(extended)
}

fn quote(value: &str) -> String {
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\""))
}

fn write_level_body(level: &Level, faces_section: &str) -> Result<String, CwlError> {
    let size = level.size;
    if size == 0 || size > MAX_SIZE {
        return Err(CwlError::invalid(format!("Invalid board size: {size}")));
    }
    let total = FACE_COUNT * size * size;
    if level.cells.len() != total || level.dest.len() != total {
        return Err(CwlError::invalid(
            "level buffers do not match board size".to_owned(),
        ));
    }
    let mut symbol_cells = level.cells.clone();
    let extended = reconstruct_extended(level, &mut symbol_cells)?;

    let mut out = String::new();
    out.push_str("format = \"cwl/1\"\n");
    if !level.id.is_empty() {
        out.push_str(&format!("id = {}\n", quote(&level.id)));
    }
    if !level.title.is_empty() {
        out.push_str(&format!("title = {}\n", quote(&level.title)));
    }
    if !level.pack.is_empty() {
        out.push_str(&format!("pack = {}\n", quote(&level.pack)));
    }
    if !level.difficulty.is_empty() {
        out.push_str(&format!("difficulty = {}\n", quote(&level.difficulty)));
    }
    out.push_str(&format!("size = {size}\n"));
    out.push_str(&format!("par = {}\n", level.par));
    out.push_str(&format!(
        "default_face = \"{}\"\n",
        level.default_face.as_str()
    ));
    if !extended.is_empty() {
        let items: Vec<String> = extended.iter().map(|entry| quote(entry)).collect();
        out.push_str(&format!("extended = [{}]\n", items.join(", ")));
    }
    if !level.solution.is_empty() {
        out.push_str(&format!(
            "solution = {}\n",
            quote(&level.solution.to_notation(size))
        ));
    }
    out.push_str(&format!("\n{faces_section}\n"));
    for face in Face::ALL {
        let mut grid = String::new();
        for row in 0..size {
            let mut cells_line = Vec::with_capacity(size);
            for col in 0..size {
                let index = cell_index(face, row, col, size);
                cells_line
                    .push(symbol_for(symbol_cells[index], level.dest[index] != 0)?.to_string());
            }
            grid.push_str(&cells_line.join(" "));
            grid.push('\n');
        }
        out.push_str(&format!("{} = \"\"\"\n{grid}\"\"\"\n", face.name()));
    }
    Ok(out)
}

/// Serializes a level as a single-level CWL document.
///
/// # Errors
///
/// Returns [`CwlError`] if the level buffers or pipe cells cannot be encoded.
pub fn write_level(level: &Level) -> Result<String, CwlError> {
    write_level_body(level, "[faces]")
}

/// Serializes a list of levels as a CWL pack stream.
///
/// # Errors
///
/// Returns [`CwlError`] if any level cannot be encoded.
pub fn write_pack(levels: &[Level]) -> Result<String, CwlError> {
    let mut out = String::new();
    for (index, level) in levels.iter().enumerate() {
        if index > 0 {
            out.push('\n');
        }
        out.push_str("[[levels]]\n");
        out.push_str(&write_level_body(level, "[levels.faces]")?);
    }
    Ok(out)
}
