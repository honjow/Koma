use serde_json::{json, Value};

pub fn manifest() -> Value {
    serde_json::from_str(include_str!("../capabilities-v2.json")).unwrap()
}

pub fn response(op: &str, req: &Value, rich: bool) -> Option<Value> {
    match op {
        "get_authentication" => Some(json!({
            "authentication": manifest()["authentication"],
            "authenticated": req["settings"]["demoAccount"] == true
        })),
        "authenticate" => Some(json!({"authenticated":true})),
        "logout" => Some(json!({"authenticated":false})),
        "get_settings" if !rich => Some(json!({"settings":[
            {"id":"caption","kind":"string","label":"页脚","default":"灯塔"},
            {"id":"words","kind":"string","label":"关键词","default":"海风,,船"},
            {"id":"scale","kind":"range","label":"字号","min":8,"max":40,"step":1,"default":9}
        ]})),
        "get_settings" => Some(form(&req["args"]["settingValues"])),
        _ => None,
    }
}

fn form(saved: &Value) -> Value {
    let mut form: Value = serde_json::from_str(include_str!("../settings-v2.json")).unwrap();
    // The old editor and the new editor intentionally share keys. No migration on read.
    if saved["legacy"] == true {
        for item in form["settings"].as_array_mut().unwrap() {
            if item["id"] == "words" {
                *item = json!({"id":"words","kind":"string","label":"旧关键词（输入 海风,,船）","default":"海风,船"});
            } else if item["id"] == "scale" {
                *item = json!({"id":"scale","kind":"number","label":"旧字号（输入 9）","minValue":8,"maxValue":40,"step":1,"default":16});
            }
        }
    }
    form
}

pub fn page(req: &Value, line: &str) -> String {
    let s = &req["settings"];
    let Some(caption) = s["caption"].as_str() else {
        return line.to_owned();
    };
    format!("{line} · {caption}")
}
