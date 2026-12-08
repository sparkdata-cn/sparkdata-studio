//! 有界文档解析与导出；不执行文档代码、公式、链接或任意命令。
use crate::error::AppError;
use calamine::{Reader, Xlsx};
use lopdf::{Document, Object, Stream, dictionary};
use serde::Deserialize;
use serde_json::{Value, json};
use std::io::{Cursor, Read, Write};

pub const MAX_FILE: usize = 6 * 1024 * 1024;
const MAX_TEXT: usize = 120_000;
fn invalid() -> AppError {
    AppError::bad(
        "document_invalid",
        "文件损坏、加密或超出处理范围，请转换为较小的普通文档",
    )
}
fn limit() -> AppError {
    AppError::bad(
        "document_limit",
        "文件内容过多，请拆分后上传：最多100页、20张表、每表1万行和128列、12万字",
    )
}
pub fn mime(ext: &str) -> Option<&'static str> {
    Some(match ext {
        "txt" => "text/plain",
        "csv" => "text/csv",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "pdf" => "application/pdf",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        _ => return None,
    })
}
fn xml_text(xml: &str) -> Result<String, AppError> {
    let mut reader = quick_xml::Reader::from_str(xml);
    let mut result = String::new();
    loop {
        use quick_xml::events::Event;
        match reader.read_event().map_err(|_| invalid())? {
            Event::Text(e) => result.push_str(&e.decode().map_err(|_| invalid())?),
            Event::GeneralRef(e) => {
                let s = e.decode().map_err(|_| invalid())?;
                if let Some(c) = quick_xml::escape::resolve_predefined_entity(&s) {
                    result.push_str(c);
                } else if let Some(c) = s
                    .strip_prefix("#x")
                    .and_then(|s| u32::from_str_radix(s, 16).ok())
                    .or_else(|| s.strip_prefix('#').and_then(|s| s.parse().ok()))
                    .and_then(char::from_u32)
                {
                    result.push(c);
                }
            }
            Event::End(e) if matches!(e.local_name().as_ref(), b"p" | b"tr") => result.push('\n'),
            Event::End(e) if e.local_name().as_ref() == b"tc" => result.push('\t'),
            Event::Empty(e) if matches!(e.local_name().as_ref(), b"br" | b"tab") => {
                result.push(' ')
            }
            Event::DocType(_) => return Err(invalid()),
            Event::Eof => break,
            _ => {}
        }
        if result.chars().count() > MAX_TEXT {
            return Err(limit());
        }
    }
    Ok(result)
}
fn zip_check(bytes: &[u8]) -> Result<zip::ZipArchive<Cursor<&[u8]>>, AppError> {
    let mut archive = zip::ZipArchive::new(Cursor::new(bytes)).map_err(|_| invalid())?;
    if archive.len() > 512 {
        return Err(limit());
    }
    let mut total = 0u64;
    let mut actual_total = 0u64;
    for i in 0..archive.len() {
        let f = archive.by_index(i).map_err(|_| invalid())?;
        total = total.checked_add(f.size()).ok_or_else(limit)?;
        if total > 32 * 1024 * 1024 || f.size() > 16 * 1024 * 1024 || f.enclosed_name().is_none() {
            return Err(limit());
        }
        if f.name().map_err(|_| invalid())?.ends_with("vbaProject.bin") {
            return Err(invalid());
        }
        let actual = std::io::copy(&mut f.take(16 * 1024 * 1024 + 1), &mut std::io::sink())
            .map_err(|_| invalid())?;
        actual_total += actual;
        if actual > 16 * 1024 * 1024 || actual_total > 32 * 1024 * 1024 {
            return Err(limit());
        }
    }
    Ok(archive)
}
pub fn parse(ext: &str, bytes: &[u8]) -> Result<Value, AppError> {
    if bytes.is_empty() || bytes.len() > MAX_FILE {
        return Err(limit());
    }
    let result = match ext {
        "txt" | "csv" => {
            let text = std::str::from_utf8(bytes)
                .map_err(|_| AppError::bad("document_encoding", "请将文字文件另存为UTF-8后上传"))?
                .trim_start_matches('\u{feff}');
            if text.contains('\0') {
                return Err(invalid());
            }
            json!({"text":text,"format":ext,"notice":if ext=="csv" {"CSV保留原始分隔符和原值，不执行公式"} else {"用户提供的文件内容，未经外部核实"}})
        }
        "docx" => {
            let mut z = zip_check(bytes)?;
            let mut xml = String::new();
            z.by_name("word/document.xml")
                .map_err(|_| invalid())?
                .take(16 * 1024 * 1024 + 1)
                .read_to_string(&mut xml)
                .map_err(|_| invalid())?;
            json!({"text":xml_text(&xml)?,"format":"docx","notice":"读取正文与表格文字；不含图片、批注、页眉页脚或修订视图"})
        }
        "xlsx" => {
            let mut z = zip_check(bytes)?;
            // 防止稀疏单元格坐标使解析器分配超大二维数组。
            for i in 0..z.len() {
                let mut f = z.by_index(i).map_err(|_| invalid())?;
                if f.name()
                    .map_err(|_| invalid())?
                    .starts_with("xl/worksheets/")
                    && f.name().map_err(|_| invalid())?.ends_with(".xml")
                {
                    let mut xml = String::new();
                    f.read_to_string(&mut xml).map_err(|_| invalid())?;
                    let mut r = quick_xml::Reader::from_str(&xml);
                    loop {
                        use quick_xml::events::Event;
                        match r.read_event().map_err(|_| invalid())? {
                            Event::Start(e) | Event::Empty(e)
                                if e.local_name().as_ref() == b"c" =>
                            {
                                for a in e.attributes() {
                                    let a = a.map_err(|_| invalid())?;
                                    if a.key.as_ref() == b"r" {
                                        let s =
                                            std::str::from_utf8(&a.value).map_err(|_| invalid())?;
                                        let mut col = 0u64;
                                        for b in s.bytes().take_while(u8::is_ascii_alphabetic) {
                                            col = col
                                                .checked_mul(26)
                                                .and_then(|v| {
                                                    v.checked_add(u64::from(
                                                        b.to_ascii_uppercase() - b'A' + 1,
                                                    ))
                                                })
                                                .ok_or_else(limit)?;
                                        }
                                        let row = s
                                            .trim_start_matches(char::is_alphabetic)
                                            .parse::<u32>()
                                            .map_err(|_| invalid())?;
                                        if col > 128 || row > 10000 {
                                            return Err(limit());
                                        }
                                    }
                                }
                            }
                            Event::DocType(_) => return Err(invalid()),
                            Event::Eof => break,
                            _ => {}
                        }
                    }
                }
            }
            let mut book: Xlsx<_> =
                calamine::open_workbook_from_rs(Cursor::new(bytes)).map_err(|_| invalid())?;
            let names = book.sheet_names().to_vec();
            if names.len() > 20 {
                return Err(limit());
            }
            let mut text = String::new();
            let mut sheets = vec![];
            for name in names {
                let range = book.worksheet_range(&name).map_err(|_| invalid())?;
                if range.height() > 10000 || range.width() > 128 {
                    return Err(limit());
                }
                text.push_str(&format!("\n工作表：{name}\n"));
                for (i, row) in range.rows().enumerate() {
                    let cells = row.iter().map(ToString::to_string).collect::<Vec<_>>();
                    text.push_str(&format!(
                        "行{}\t{}\n",
                        i + range.start().map_or(1, |p| p.0 as usize + 1),
                        cells.join("\t")
                    ));
                    if text.chars().count() > MAX_TEXT {
                        return Err(limit());
                    }
                }
                sheets.push(json!({"name":name,"rows":range.height(),"columns":range.width(),"start":range.start()}));
            }
            json!({"text":text,"format":"xlsx","sheets":sheets,"notice":"单元格为文件保存的原值/公式缓存值，公式没有重新计算；空缓存不等于零"})
        }
        "pdf" => {
            if !bytes.starts_with(b"%PDF-") {
                return Err(invalid());
            }
            let doc = Document::load_mem(bytes).map_err(|_| invalid())?;
            if doc.is_encrypted() {
                return Err(invalid());
            }
            if doc.get_pages().len() > 100 || doc.objects.len() > 20000 {
                return Err(limit());
            }
            // pdf-extract不渲染页面，不执行PDF动作或访问外部链接。
            let pages =
                std::panic::catch_unwind(|| pdf_extract::extract_text_from_mem_by_pages(bytes))
                    .map_err(|_| invalid())?
                    .map_err(|_| invalid())?;
            let text = pages
                .iter()
                .enumerate()
                .map(|(i, p)| format!("\n第{}页\n{}", i + 1, p))
                .collect::<Vec<_>>()
                .join("\n");
            if pages.iter().all(|p| p.trim().is_empty()) {
                return Err(AppError::bad(
                    "pdf_image_only",
                    "此PDF没有可读取的文字层，请上传清晰页面图片进行识别",
                ));
            }
            json!({"text":text,"pages":pages.len(),"format":"pdf","notice":"PDF文字层提取，复杂表格阅读顺序可能变化，请核对原件"})
        }
        _ => {
            return Err(AppError::bad(
                "file_type",
                "支持XLSX、DOCX、PDF、TXT、CSV和PNG/JPG/WebP图片；旧DOC/XLS请另存新格式",
            ));
        }
    };
    if result["text"].as_str().unwrap_or("").chars().count() > MAX_TEXT {
        return Err(limit());
    }
    if !crate::agent::safe_text(result["text"].as_str().unwrap_or("")) {
        return Err(AppError::bad(
            "file_secret",
            "文件含疑似密钥，请先移除后上传",
        ));
    }
    Ok(result)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Export {
    pub format: String,
    pub title: String,
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub columns: Vec<String>,
    #[serde(default)]
    pub rows: Vec<Vec<String>>,
    #[serde(default)]
    pub source: String,
    #[serde(default)]
    pub chart: Option<Chart>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Chart {
    pub kind: String,
    pub labels: Vec<String>,
    pub values: Vec<f64>,
    pub unit: String,
}
fn escaped(s: &str) -> String {
    quick_xml::escape::escape(s).into_owned()
}
fn zip_document(files: Vec<(&str, String)>) -> Result<Vec<u8>, AppError> {
    let mut w = zip::ZipWriter::new(Cursor::new(Vec::new()));
    for (name, content) in files {
        w.start_file(
            name,
            zip::write::SimpleFileOptions::default()
                .compression_method(zip::CompressionMethod::Deflated),
        )
        .map_err(|_| invalid())?;
        w.write_all(content.as_bytes()).map_err(|_| invalid())?;
    }
    Ok(w.finish().map_err(|_| invalid())?.into_inner())
}
pub fn generate(q: &Export) -> Result<Vec<u8>, AppError> {
    if q.title.trim().is_empty()
        || q.title.chars().count() > 80
        || q.text.chars().count() > 12000
        || q.source.chars().count() > 800
        || q.columns.len() > 20
        || q.rows.len() > 200
        || q.rows
            .iter()
            .any(|r| r.len() != q.columns.len() || r.iter().any(|c| c.chars().count() > 500))
        || q.columns.iter().any(|s| s.chars().count() > 80)
    {
        return Err(limit());
    }
    if !crate::agent::safe_text(&format!(
        "{}{}{}{:?}{:?}",
        q.title, q.text, q.source, q.columns, q.rows
    )) {
        return Err(AppError::bad("file_secret", "生成内容含疑似密钥，已拦截"));
    }
    let footer = format!(
        "来源：{}\n由 SparkData Studio AI 整理，请核对原始资料。",
        if q.source.trim().is_empty() {
            "用户提供内容或模型观点；未附可核实市场来源"
        } else {
            &q.source
        }
    );
    let text = format!(
        "{}\n\n{}\n\n{}\n{}\n\n{}",
        q.title,
        q.text,
        q.columns.join("\t"),
        q.rows
            .iter()
            .map(|r| r.join("\t"))
            .collect::<Vec<_>>()
            .join("\n"),
        footer
    );
    match q.format.as_str() {
        "txt" => Ok(text.into_bytes()),
        "csv" => {
            if q.columns.is_empty() {
                return Err(AppError::bad("table_required", "CSV需要列名和数据行"));
            }
            let cell = |s: &str| {
                let prefix = if s.trim_start().starts_with(['=', '+', '-', '@', '\t', '\r'])
                    && s.trim().parse::<rust_decimal::Decimal>().is_err()
                {
                    "'"
                } else {
                    ""
                };
                format!("\"{}{}\"", prefix, s.replace('"', "\"\""))
            };
            let rows = std::iter::once(&q.columns)
                .chain(q.rows.iter())
                .map(|r| r.iter().map(|s| cell(s)).collect::<Vec<_>>().join(","))
                .collect::<Vec<_>>()
                .join("\r\n");
            Ok(format!("\u{feff}{rows}\r\n").into_bytes())
        }
        "xlsx" => {
            if q.columns.is_empty() {
                return Err(AppError::bad("table_required", "Excel需要列名和数据行"));
            }
            let mut book = rust_xlsxwriter::Workbook::new();
            let sheet = book.add_worksheet();
            sheet.set_name("研究数据").map_err(|_| invalid())?;
            sheet.set_freeze_panes(1, 0).map_err(|_| invalid())?;
            let format = rust_xlsxwriter::Format::new()
                .set_bold()
                .set_background_color("DCE8E0");
            for (c, v) in q.columns.iter().enumerate() {
                sheet
                    .write_string_with_format(0, c as u16, v, &format)
                    .map_err(|_| invalid())?;
                sheet
                    .set_column_width(c as u16, 22)
                    .map_err(|_| invalid())?;
            }
            // 金融值保持十进制字符串，避免Excel浮点精度和公式注入。
            for (r, row) in q.rows.iter().enumerate() {
                for (c, v) in row.iter().enumerate() {
                    sheet
                        .write_string((r + 1) as u32, c as u16, v)
                        .map_err(|_| invalid())?;
                }
            }
            let note = book.add_worksheet();
            note.set_name("说明与来源").map_err(|_| invalid())?;
            for (i, line) in text.lines().take(4).chain(footer.lines()).enumerate() {
                note.write_string(i as u32, 0, line)
                    .map_err(|_| invalid())?;
            }
            note.set_column_width(0, 80).map_err(|_| invalid())?;
            book.save_to_buffer().map_err(|_| invalid())
        }
        "docx" => {
            let p = |s: &str| {
                format!(
                    "<w:p><w:r><w:t xml:space=\"preserve\">{}</w:t></w:r></w:p>",
                    escaped(s)
                )
            };
            let mut body = format!(
                "{}{}",
                p(&q.title),
                q.text.lines().map(p).collect::<String>()
            );
            if !q.columns.is_empty() {
                body.push_str("<w:tbl><w:tblPr><w:tblBorders><w:top w:val=\"single\"/><w:bottom w:val=\"single\"/><w:insideH w:val=\"single\"/></w:tblBorders></w:tblPr>");
                for row in std::iter::once(&q.columns).chain(q.rows.iter()) {
                    body.push_str("<w:tr>");
                    for c in row {
                        body.push_str(&format!("<w:tc>{}</w:tc>", p(c)));
                    }
                    body.push_str("</w:tr>");
                }
                body.push_str("</w:tbl>");
            }
            body.push_str(&p(&footer));
            zip_document(vec![("[Content_Types].xml",r#"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#.into()),("_rels/.rels",r#"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#.into()),("word/document.xml",format!(r#"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>{body}<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1000" w:bottom="1000" w:left="1000" w:right="1000"/></w:sectPr></w:body></w:document>"#))])
        }
        "pdf" => pdf(&text),
        "svg" => chart(q, &footer),
        _ => Err(AppError::bad(
            "export_format",
            "可生成XLSX、DOCX、PDF、TXT、CSV或SVG图表",
        )),
    }
}
fn load_pdf_font() -> Result<Vec<u8>, AppError> {
    if let Some(bytes) = crate::embedded_web::raw_bytes("assets/assets/fonts/NotoSansSC.ttf") {
        return Ok(bytes);
    }
    for candidate in [
        "apps/flutter/assets/fonts/NotoSansSC.ttf",
        "web/assets/assets/fonts/NotoSansSC.ttf",
        "resources/NotoSansSC.ttf",
    ] {
        if let Ok(bytes) = std::fs::read(candidate) {
            return Ok(bytes);
        }
    }
    Err(AppError::unavailable(
        "font_unavailable",
        "未找到 NotoSansSC.ttf 字体文件，无法生成中文字体 PDF（可改用 DOCX/XLSX/CSV/SVG 导出）",
    ))
}

fn pdf(text: &str) -> Result<Vec<u8>, AppError> {
    let font_owned = load_pdf_font()?;
    let font = font_owned.as_slice();
    let face = ttf_parser::Face::parse(font, 0).map_err(|_| invalid())?;
    let upm = f64::from(face.units_per_em());
    let mut d = Document::with_version("1.7");
    let mut mapper = subsetter::GlyphRemapper::new();
    for c in text.chars().chain("0123456789□ ".chars()) {
        mapper.remap(face.glyph_index(c).unwrap_or(ttf_parser::GlyphId(0)).0);
    }
    let subset = subsetter::subset(font, 0, &mapper).map_err(|_| invalid())?;
    let fontfile = d.add_object(Stream::new(
        dictionary! {"Length1"=>subset.len() as i64},
        subset,
    ));
    let descriptor=d.add_object(dictionary!{"Type"=>"FontDescriptor","FontName"=>"NotoSansSC","Flags"=>4,"FontBBox"=>vec![(-1000).into(),(-1000).into(),2000.into(),2000.into()],"ItalicAngle"=>0,"Ascent"=>1000,"Descent"=>-250,"CapHeight"=>750,"StemV"=>80,"FontFile2"=>fontfile});
    let mut map = vec![0u8; 65536 * 2];
    let mut widths = vec![];
    let mut chars = std::collections::BTreeSet::new();
    for c in text
        .chars()
        .chain("0123456789□ ".chars())
        .filter(|c| !c.is_control())
    {
        let c = if c as u32 > 65535 { '□' } else { c };
        chars.insert(c);
    }
    for c in chars {
        let cid = c as u32;
        let glyph = face.glyph_index(c).unwrap_or(ttf_parser::GlyphId(0));
        map[cid as usize * 2..cid as usize * 2 + 2]
            .copy_from_slice(&mapper.get(glyph.0).unwrap_or(0).to_be_bytes());
        widths.push(Object::Integer(cid.into()));
        widths.push(Object::Array(vec![Object::Integer(
            (f64::from(face.glyph_hor_advance(glyph).unwrap_or(1000)) / upm * 1000.) as i64,
        )]));
    }
    let glyphmap = d.add_object(Stream::new(dictionary! {}, map));
    let descendant=d.add_object(dictionary!{"Type"=>"Font","Subtype"=>"CIDFontType2","BaseFont"=>"NotoSansSC","CIDSystemInfo"=>dictionary!{"Registry"=>Object::string_literal("Adobe"),"Ordering"=>Object::string_literal("Identity"),"Supplement"=>0},"FontDescriptor"=>descriptor,"CIDToGIDMap"=>glyphmap,"DW"=>1000,"W"=>widths});
    let cmap=d.add_object(Stream::new(dictionary!{},b"/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /Adobe-Identity-UCS def /CMapType 2 def 1 begincodespacerange <0000> <FFFF> endcodespacerange 1 beginbfrange <0000> <FFFF> <0000> endbfrange endcmap CMapName currentdict /CMap defineresource pop end end".to_vec()));
    let f=d.add_object(dictionary!{"Type"=>"Font","Subtype"=>"Type0","BaseFont"=>"NotoSansSC","Encoding"=>"Identity-H","DescendantFonts"=>vec![descendant.into()],"ToUnicode"=>cmap});
    let pages_id = d.new_object_id();
    let mut pages = vec![];
    let mut lines = vec![];
    for line in text.lines() {
        let mut buf = String::new();
        let mut w = 0.;
        for c in line.chars() {
            let c = if c as u32 > 65535 {
                '□'
            } else if c == '\t' {
                ' '
            } else {
                c
            };
            let cw = f64::from(
                face.glyph_hor_advance(face.glyph_index(c).unwrap_or(ttf_parser::GlyphId(0)))
                    .unwrap_or(1000),
            ) / upm
                * 11.;
            if w + cw > 493. {
                lines.push(std::mem::take(&mut buf));
                w = 0.;
            }
            buf.push(c);
            w += cw;
        }
        lines.push(buf);
    }
    for (page, chunk) in lines.chunks(42).enumerate() {
        let mut content = String::from("BT 0.16 w 2 Tr /F1 11 Tf 50 790 Td 17 TL\n");
        for line in chunk {
            let hex = line
                .encode_utf16()
                .map(|c| format!("{c:04X}"))
                .collect::<String>();
            content.push_str(&format!("<{hex}> Tj T*\n"));
        }
        content.push_str("ET\n");
        let page_text = format!("{}", page + 1)
            .encode_utf16()
            .map(|c| format!("{c:04X}"))
            .collect::<String>();
        content.push_str(&format!("BT /F1 9 Tf 290 30 Td <{page_text}> Tj ET"));
        let c = d.add_object(Stream::new(dictionary! {}, content.into_bytes()));
        let p=d.add_object(dictionary!{"Type"=>"Page","Parent"=>pages_id,"MediaBox"=>vec![0.into(),0.into(),595.into(),842.into()],"Contents"=>c,"Resources"=>dictionary!{"Font"=>dictionary!{"F1"=>f}}});
        pages.push(p.into());
    }
    let count = pages.len();
    d.objects.insert(
        pages_id,
        dictionary! {"Type"=>"Pages","Kids"=>pages,"Count"=>count as i64}.into(),
    );
    let root = d.add_object(dictionary! {"Type"=>"Catalog","Pages"=>pages_id});
    d.trailer.set("Root", root);
    d.compress();
    let mut out = vec![];
    d.save_to(&mut out).map_err(|_| invalid())?;
    Ok(out)
}
fn chart(q: &Export, footer: &str) -> Result<Vec<u8>, AppError> {
    let c = q
        .chart
        .as_ref()
        .ok_or_else(|| AppError::bad("chart_required", "图表需要类别、数值和单位"))?;
    if !matches!(c.kind.as_str(), "bar" | "line")
        || c.labels.len() < 2
        || c.labels.len() > 20
        || c.labels.len() != c.values.len()
        || c.labels.iter().any(|s| s.chars().count() > 16)
        || c.values.iter().any(|n| !n.is_finite() || n.abs() > 1e15)
        || c.unit.chars().count() > 20
    {
        return Err(AppError::bad(
            "chart_invalid",
            "图表支持2至20个类别的柱状图或折线图，请检查数值",
        ));
    }
    let min = c.values.iter().copied().fold(0., f64::min);
    let max = c.values.iter().copied().fold(0., f64::max);
    let span = (max - min).max(1.);
    let y = |n: f64| 360. - (n - min) / span * 260.;
    let step = 680. / c.values.len() as f64;
    let mut s = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="800" height="470" viewBox="0 0 800 470" role="img"><title>{}</title><rect width="800" height="470" fill="#101b19"/><g font-family="Noto Sans SC, sans-serif" fill="#e6efeb"><text x="40" y="32" font-size="20">{}</text><text x="40" y="59" font-size="12">单位：{}</text><path d="M60 {} H750" stroke="#7e9590"/>"##,
        escaped(&q.title),
        escaped(&q.title),
        escaped(&c.unit),
        y(0.)
    );
    let mut points = vec![];
    for (i, (label, v)) in c.labels.iter().zip(&c.values).enumerate() {
        let x = 70. + (i as f64 + 0.5) * step;
        let value_y = y(*v);
        let zero = y(0.);
        if c.kind == "bar" {
            s.push_str(&format!(
                r##"<rect x="{}" y="{}" width="{}" height="{}" fill="{}"/>"##,
                x - step * 0.28,
                value_y.min(zero),
                step * 0.56,
                (zero - value_y).abs().max(1.),
                if *v < 0. { "#5cc8a0" } else { "#ec8182" }
            ));
        }
        points.push(format!("{x},{value_y}"));
        s.push_str(&format!(r##"<text x="{x}" y="{}" text-anchor="middle" font-size="11">{v}</text><text x="{x}" y="388" text-anchor="end" transform="rotate(-25 {x} 388)" font-size="11">{}</text>"##,value_y-7.,escaped(label)));
    }
    if c.kind == "line" {
        s.push_str(&format!(
            r##"<polyline points="{}" fill="none" stroke="#a8d98c" stroke-width="2"/>"##,
            points.join(" ")
        ));
    }
    let f = footer
        .lines()
        .next()
        .unwrap_or("")
        .chars()
        .take(72)
        .collect::<String>();
    s.push_str(&format!(
        r#"<text x="40" y="446" font-size="11">{}</text></g></svg>"#,
        escaped(&f)
    ));
    Ok(s.into_bytes())
}
