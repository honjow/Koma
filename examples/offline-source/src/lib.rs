//! Single work, two chapters, no host imports. All IDs are stable across requests.
use serde_json::{json, Value};

const BOOK: &str = "book:signal";
const TITLE: &str = "灯塔来信";
const CHAPTERS: [(&str, &str, &str); 2] = [
    (
        "signal:east",
        "晨雾",
        "清晨，守塔人在窗台发现一封沾着海盐的信。",
    ),
    (
        "signal:west",
        "归航",
        "黄昏，信里画的那艘蓝色小船驶进了港湾。",
    ),
];

fn book() -> Value {
    json!({"id":BOOK, "title":TITLE, "authors":["Koma"], "status":"completed",
           "description":"海边的一天。", "contentRating":"safe"})
}

#[cfg(feature = "capabilities-v2")]
mod settings;

fn run(op: &str, req: &Value) -> Result<Value, &'static str> {
    let args = &req["args"];
    let end = json!({"hasMore":false, "nextCursor":null});
    let supports = |feature: &str| {
        req["hostFeatures"]
            .as_array()
            .is_some_and(|features| features.iter().any(|v| v == feature))
    };
    #[cfg(feature = "capabilities-v2")]
    if let Some(data) = settings::response(op, req, supports("source_settings_v2")) {
        return Ok(data);
    }
    match op {
        "source_info" => {
            let mut info: Value = serde_json::from_str(include_str!("../manifest.json")).unwrap();
            #[cfg(feature = "capabilities-v2")]
            for (key, value) in settings::manifest().as_object().unwrap() {
                info[key] = value.clone();
            }
            info["language"] = info["lang"].take();
            info["apiVersion"] = json!("0.2");
            info.as_object_mut().unwrap().retain(|k, _| {
                !matches!(
                    k.as_str(),
                    "icon" | "nsfw" | "homepage" | "chapterOrder" | "lang"
                )
            });
            Ok(json!({"sourceInfo":info, "capabilities":{
                "listings":true,"mangaList":true,"search":true,"mangaDetail":true,
                "chapters":true,"pages":true,"filters":false,"settings":cfg!(feature = "capabilities-v2"),
                "home":false,"imageRequest":false}}))
        }
        "get_listings" => {
            Ok(json!({"listings":[{"id":"stories","name":"短篇","supportsFilters":false}]}))
        }
        "get_manga_list" | "search" => {
            let matches = op == "get_manga_list"
                || TITLE.contains(args["query"].as_str().unwrap_or("").trim());
            let items = if matches && args["page"]["cursor"].is_null() {
                vec![book()]
            } else {
                vec![]
            };
            Ok(json!({"items":items,"page":end}))
        }
        "get_manga" if args["mangaId"] == BOOK => Ok(json!({"manga":book()})),
        "get_chapters" if args["mangaId"] == BOOK => {
            // Legacy hosts use the manifest's oldest_first catalog order.
            let ordered = supports("chapter_reading_order_v1");
            let rows: Vec<_> = CHAPTERS
                .iter()
                .enumerate()
                .map(|(i, (id, title, _))| {
                    let mut row = json!({"id":id,"mangaId":BOOK,"title":title,"pageCount":1});
                    if ordered {
                        row["readingGroup"] = json!("main");
                        row["readingOrder"] = json!(i);
                        row["continuationEligible"] = json!(true);
                    }
                    row
                })
                .collect();
            #[cfg(feature = "capabilities-v2")]
            if supports("source_setting_observations_v1") && supports("source_settings_v2") {
                return Ok(json!({"items":rows,"page":end,"settingObservations":{"groups":["Harbor","Coast","North"]}}));
            }
            Ok(json!({"items":rows,"page":end}))
        }
        "get_pages" => {
            let (id, title, line) = CHAPTERS
                .iter()
                .find(|(id, _, _)| args["chapterId"] == *id)
                .ok_or("invalid_request")?;
            if !supports("text_page_image_v1") {
                return Err("host_feature_required");
            }
            #[cfg(feature = "capabilities-v2")]
            let line = settings::page(req, line);
            Ok(
                json!({"pages":[{"id":format!("{id}:1"),"index":0,"image":{"kind":"text",
                "text":{"template":"webtoon-author-notes","heading":title,"paragraphs":[line]}}}]}),
            )
        }
        "get_manga" | "get_chapters" => Err("invalid_request"),
        _ => Err("not_implemented"),
    }
}

// The host reads the 16-byte header and JSON before calling koma_source_free.
fn reply(op: &str, result: Result<Value, &'static str>) -> *mut u8 {
    let mut response = json!({"type":"response","version":1,"operation":op,"ok":result.is_ok(),
                              "warnings":[],"hostHints":{"network":false}});
    match result {
        Ok(data) => response["data"] = data,
        Err(code) => response["error"] = json!({"code":code,"message":code}),
    }
    let body = serde_json::to_vec(&response).unwrap();
    let mut buf = Vec::new();
    for word in [
        0x4B4F4D41,
        u32::from(response["ok"] == true),
        body.len() as u32,
        0,
    ] {
        buf.extend(word.to_le_bytes());
    }
    buf.extend(body);
    Box::into_raw(buf.into_boxed_slice()) as *mut u8
}

#[no_mangle]
pub extern "C" fn koma_source_init(_ptr: u32, _len: u32) -> i32 {
    0
}

#[no_mangle]
pub extern "C" fn koma_source_info() -> *mut u8 {
    reply("source_info", run("source_info", &Value::Null))
}

/// # Safety
/// The host passes a live result exactly once, with its original header.
#[no_mangle]
pub unsafe extern "C" fn koma_source_free(ptr: *mut u8) {
    let len = ptr.add(8).cast::<u32>().read_unaligned() as usize;
    drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(
        ptr,
        16 + len,
    )));
}

macro_rules! export {
    ($symbol:ident, $op:literal) => {
        /// # Safety
        /// The host lends a readable JSON buffer for the duration of this call.
        #[no_mangle]
        pub unsafe extern "C" fn $symbol(ptr: *const u8, len: usize) -> *mut u8 {
            if ptr.is_null() || len == 0 {
                return reply($op, Err("invalid_request"));
            }
            let req = serde_json::from_slice(std::slice::from_raw_parts(ptr, len));
            reply(
                $op,
                req.map_err(|_| "invalid_request")
                    .and_then(|v| run($op, &v)),
            )
        }
    };
}
export!(koma_source_get_listings, "get_listings");
export!(koma_source_get_manga_list, "get_manga_list");
export!(koma_source_search, "search");
export!(koma_source_get_manga, "get_manga");
export!(koma_source_get_chapters, "get_chapters");
export!(koma_source_get_pages, "get_pages");
export!(koma_source_get_filters, "get_filters");
export!(koma_source_get_settings, "get_settings");
export!(koma_source_get_home, "get_home");
export!(koma_source_get_image_request, "get_image_request");
#[cfg(feature = "capabilities-v2")]
export!(koma_source_get_authentication, "get_authentication");
#[cfg(feature = "capabilities-v2")]
export!(koma_source_authenticate, "authenticate");
#[cfg(feature = "capabilities-v2")]
export!(koma_source_logout, "logout");
