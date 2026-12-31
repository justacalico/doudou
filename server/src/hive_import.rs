use std::collections::HashMap;
use std::io::Read;

use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use serde_json::{Map, Value};

#[derive(Debug, thiserror::Error)]
pub enum HiveImportError {
    #[error("invalid hive frame")]
    InvalidFrame,
    #[error("unsupported hive value type {0}")]
    UnsupportedType(u8),
    #[error("invalid zip archive")]
    Zip,
}

pub struct HiveBox {
    pub name: String,
    pub values: HashMap<String, Value>,
}

struct Reader<'a> {
    bytes: &'a [u8],
    offset: usize,
}

impl<'a> Reader<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, offset: 0 }
    }

    fn remaining(&self) -> usize {
        self.bytes.len().saturating_sub(self.offset)
    }

    fn take(&mut self, count: usize) -> Result<&'a [u8], HiveImportError> {
        if self.remaining() < count {
            return Err(HiveImportError::InvalidFrame);
        }
        let out = &self.bytes[self.offset..self.offset + count];
        self.offset += count;
        Ok(out)
    }

    fn u8(&mut self) -> Result<u8, HiveImportError> {
        Ok(self.take(1)?[0])
    }

    fn u32(&mut self) -> Result<u32, HiveImportError> {
        Ok(u32::from_le_bytes(
            self.take(4)?
                .try_into()
                .map_err(|_| HiveImportError::InvalidFrame)?,
        ))
    }

    fn f64(&mut self) -> Result<f64, HiveImportError> {
        Ok(f64::from_le_bytes(
            self.take(8)?
                .try_into()
                .map_err(|_| HiveImportError::InvalidFrame)?,
        ))
    }

    fn string(&mut self) -> Result<String, HiveImportError> {
        let len = self.u32()? as usize;
        String::from_utf8(self.take(len)?.to_vec()).map_err(|_| HiveImportError::InvalidFrame)
    }

    fn value(&mut self) -> Result<Value, HiveImportError> {
        let type_id = self.u8()?;
        self.typed_value(type_id)
    }

    fn typed_value(&mut self, type_id: u8) -> Result<Value, HiveImportError> {
        match type_id {
            0 => Ok(Value::Null),
            1 => {
                let value = self.f64()?;
                Ok(Value::from(value as i64))
            }
            2 => Ok(serde_json::Number::from_f64(self.f64()?)
                .map(Value::Number)
                .unwrap_or(Value::Null)),
            3 => Ok(Value::Bool(self.u8()? > 0)),
            4 => Ok(Value::String(self.string()?)),
            5 => {
                let len = self.u32()? as usize;
                Ok(Value::String(STANDARD.encode(self.take(len)?)))
            }
            6 | 7 => {
                let len = self.u32()? as usize;
                let mut out = Vec::new();
                for _ in 0..len {
                    let number = self.f64()?;
                    if type_id == 6 {
                        out.push(Value::from(number as i64));
                    } else {
                        out.push(
                            serde_json::Number::from_f64(number)
                                .map(Value::Number)
                                .unwrap_or(Value::Null),
                        );
                    }
                }
                Ok(Value::Array(out))
            }
            8 => {
                let len = self.u32()? as usize;
                let mut out = Vec::new();
                for _ in 0..len {
                    out.push(Value::Bool(self.u8()? > 0));
                }
                Ok(Value::Array(out))
            }
            9 => {
                let len = self.u32()? as usize;
                let mut out = Vec::new();
                for _ in 0..len {
                    out.push(Value::String(self.string()?));
                }
                Ok(Value::Array(out))
            }
            10 => {
                let len = self.u32()? as usize;
                let mut out = Vec::new();
                for _ in 0..len {
                    out.push(self.value()?);
                }
                Ok(Value::Array(out))
            }
            11 => {
                let len = self.u32()? as usize;
                let mut out = Map::new();
                for _ in 0..len {
                    let key = self.value()?;
                    let value = self.value()?;
                    let key = match key {
                        Value::String(key) => key,
                        other => other.to_string(),
                    };
                    out.insert(key, value);
                }
                Ok(Value::Object(out))
            }
            other => Err(HiveImportError::UnsupportedType(other)),
        }
    }
}

pub fn parse_hive_box(name: &str, bytes: &[u8]) -> Result<HiveBox, HiveImportError> {
    let mut reader = Reader::new(bytes);
    let mut values = HashMap::new();
    while reader.remaining() >= 4 {
        let frame_start = reader.offset;
        let frame_length = reader.u32()? as usize;
        if frame_length < 8 || reader.remaining() < frame_length - 4 {
            break;
        }
        let crc_offset = reader.offset + frame_length - 8;
        if crc_offset + 4 > bytes.len() {
            break;
        }
        let expected = u32::from_le_bytes(
            bytes[crc_offset..crc_offset + 4]
                .try_into()
                .map_err(|_| HiveImportError::InvalidFrame)?,
        );
        let actual = crc32fast::hash(&bytes[frame_start..crc_offset]);
        if actual != expected {
            break;
        }
        let payload_end = crc_offset;
        let key_type = reader.u8()?;
        let key = match key_type {
            0 => reader.u32()?.to_string(),
            1 => {
                let len = reader.u8()? as usize;
                String::from_utf8(reader.take(len)?.to_vec())
                    .map_err(|_| HiveImportError::InvalidFrame)?
            }
            _ => return Err(HiveImportError::InvalidFrame),
        };
        if reader.offset == payload_end {
            values.remove(&key);
        } else {
            match reader.value() {
                Ok(value) => {
                    values.insert(key, value);
                }
                Err(HiveImportError::UnsupportedType(_)) => {}
                Err(err) => return Err(err),
            }
        }
        reader.offset = payload_end + 4;
    }
    Ok(HiveBox {
        name: name.to_string(),
        values,
    })
}

pub fn parse_hmb(bytes: &[u8]) -> Result<Vec<HiveBox>, HiveImportError> {
    parse_hmb_where(bytes, |_| true)
}

pub fn parse_hmb_where(
    bytes: &[u8],
    include: impl Fn(&str) -> bool,
) -> Result<Vec<HiveBox>, HiveImportError> {
    let cursor = std::io::Cursor::new(bytes);
    let mut archive = zip::ZipArchive::new(cursor).map_err(|_| HiveImportError::Zip)?;
    let mut boxes = Vec::new();
    for index in 0..archive.len() {
        let mut file = archive.by_index(index).map_err(|_| HiveImportError::Zip)?;
        if !file.is_file() || !file.name().ends_with(".hive") {
            continue;
        }
        let name = file
            .name()
            .rsplit(['/', '\\'])
            .next()
            .unwrap_or(file.name())
            .trim_end_matches(".hive")
            .to_string();
        if !include(&name) {
            continue;
        }
        let mut data = Vec::new();
        file.read_to_end(&mut data)
            .map_err(|_| HiveImportError::Zip)?;
        boxes.push(parse_hive_box(&name, &data)?);
    }
    Ok(boxes)
}

pub fn legacy_song(
    value: &Value,
    backend_id: uuid::Uuid,
) -> Option<crate::models::ExternalMediaItemInput> {
    let object = value.as_object()?;
    let id = object
        .get("videoId")
        .or_else(|| object.get("id"))?
        .as_str()?
        .to_string();
    if id.is_empty() {
        return None;
    }
    let artists = object
        .get("artists")
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(|item| {
                    item.as_object()
                        .and_then(|artist| artist.get("name"))
                        .or(Some(item))
                        .and_then(Value::as_str)
                        .map(str::to_string)
                })
                .collect()
        })
        .unwrap_or_default();
    let album = object.get("album").and_then(Value::as_object);
    let artwork_url = object
        .get("thumbnails")
        .and_then(Value::as_array)
        .and_then(|items| items.first())
        .and_then(Value::as_object)
        .and_then(|thumb| thumb.get("url"))
        .and_then(Value::as_str)
        .map(str::to_string);
    Some(crate::models::ExternalMediaItemInput {
        backend_id,
        backend_item_id: id,
        kind: "song".into(),
        title: object
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("Unknown")
            .to_string(),
        artists: Some(artists),
        album: album
            .and_then(|album| album.get("name"))
            .and_then(Value::as_str)
            .map(str::to_string),
        album_id: album
            .and_then(|album| album.get("id"))
            .and_then(Value::as_str)
            .map(str::to_string),
        duration_seconds: object
            .get("duration")
            .and_then(Value::as_i64)
            .map(|v| v as i32),
        artwork_url,
        metadata: Some(value.clone()),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write_string(out: &mut Vec<u8>, value: &str) {
        out.extend((value.len() as u32).to_le_bytes());
        out.extend(value.as_bytes());
    }

    fn frame(key: &str, value_type: u8, value: &[u8]) -> Vec<u8> {
        let mut payload = vec![1, key.len() as u8];
        payload.extend(key.as_bytes());
        payload.push(value_type);
        payload.extend(value);
        let length = (payload.len() + 8) as u32;
        let mut out = length.to_le_bytes().to_vec();
        out.extend(&payload);
        let crc = crc32fast::hash(&out);
        out.extend(crc.to_le_bytes());
        out
    }

    #[test]
    fn parses_live_values_and_tombstones() {
        let mut title = Vec::new();
        write_string(&mut title, "Song");
        let mut bytes = frame("a", 4, &title);
        bytes.extend(frame("b", 3, &[1]));
        let mut deleted = vec![1, 1, b'b'];
        let length = (deleted.len() + 8) as u32;
        let mut tombstone = length.to_le_bytes().to_vec();
        tombstone.append(&mut deleted);
        let crc = crc32fast::hash(&tombstone);
        tombstone.extend(crc.to_le_bytes());
        bytes.extend(tombstone);
        let parsed = parse_hive_box("test", &bytes).unwrap();
        assert_eq!(parsed.values.get("a").and_then(Value::as_str), Some("Song"));
        assert!(!parsed.values.contains_key("b"));
    }

    #[test]
    fn parses_real_hive_backup_fixture() {
        let boxes = parse_hmb(include_bytes!("../fixtures/legacy_backup.hmb")).unwrap();
        let favorites = boxes
            .iter()
            .find(|hive_box| hive_box.name == "libfav")
            .expect("favorite box");
        let song = favorites
            .values
            .get("fixture-fav")
            .and_then(Value::as_object)
            .expect("fixture favorite");
        assert_eq!(
            song.get("title").and_then(Value::as_str),
            Some("Fixture favorite")
        );
        assert!(boxes.iter().any(|hive_box| hive_box.name == "librp"));
        assert!(boxes
            .iter()
            .any(|hive_box| hive_box.name == "libraryplaylists"));
        assert!(boxes
            .iter()
            .any(|hive_box| hive_box.name == "fixture-playlist"));
    }

    #[test]
    fn converts_legacy_song_json() {
        let backend_id = uuid::Uuid::new_v4();
        let song = legacy_song(
            &serde_json::json!({
                "videoId":"s1",
                "title":"Track",
                "artists":[{"name":"Artist"}],
                "album":{"name":"Album","id":"a1"},
                "duration":123,
                "thumbnails":[{"url":"https://img"}]
            }),
            backend_id,
        )
        .unwrap();
        assert_eq!(song.backend_item_id, "s1");
        assert_eq!(song.artists.unwrap(), vec!["Artist"]);
        assert_eq!(song.album, Some("Album".into()));
    }
}
