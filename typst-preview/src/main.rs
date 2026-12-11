use std::collections::{BTreeSet, HashMap, HashSet};
use std::io;
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use typst::diag::{FileResult, SourceDiagnostic};
use typst::foundations::{Bytes, Datetime, Duration};
use typst::layout::{Frame, FrameItem, Point, Size, Transform};
use typst::syntax::{FileId, RootedPath, Source, Span, VirtualPath, VirtualRoot};
use typst::text::{Font, FontBook};
use typst::utils::LazyHash;
use typst::{Library, LibraryExt, World, WorldExt};
use typst_kit::datetime::Time;
use typst_kit::downloader::SystemDownloader;
use typst_kit::files::{FileLoader, FileStore, FsRoot};
use typst_kit::fonts::{self, FontStore};
use typst_kit::packages::{FsPackages, SystemPackages, UniversePackages};
use typst_layout::PagedDocument;

#[derive(Deserialize)]
struct Request {
    entry: PathBuf,
    root: PathBuf,
    overlays: HashMap<PathBuf, String>,
}

#[derive(Serialize)]
struct SourceAnchor {
    file: PathBuf,
    line: usize,
    col: usize,
    page: usize,
    y: f64,
}

#[derive(Default, Serialize)]
struct Report {
    anchors: Vec<SourceAnchor>,
    dependencies: BTreeSet<PathBuf>,
    max_aspect_ratio: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

struct Files {
    project: FsRoot,
    packages: SystemPackages,
    overlays: HashMap<PathBuf, Bytes>,
}

impl Files {
    fn path(&self, id: FileId) -> Option<PathBuf> {
        matches!(id.root(), VirtualRoot::Project)
            .then(|| self.project.resolve(id.vpath()).ok())
            .flatten()
    }
}

impl FileLoader for Files {
    fn load(&self, id: FileId) -> FileResult<Bytes> {
        match id.root() {
            VirtualRoot::Project => {
                if !self.overlays.is_empty() {
                    let path = self.project.resolve(id.vpath())?;
                    if let Some(bytes) = self
                        .overlays
                        .get(&path)
                        .or_else(|| self.overlays.get(&path.canonicalize().ok()?))
                    {
                        return Ok(bytes.clone());
                    }
                }
                self.project.load(id.vpath())
            }
            VirtualRoot::Package(spec) => self.packages.obtain(spec)?.load(id.vpath()),
        }
    }
}

struct PreviewWorld {
    main: FileId,
    library: LazyHash<Library>,
    fonts: LazyLock<FontStore>,
    files: FileStore<Files>,
    now: Time,
}

impl PreviewWorld {
    fn new(request: Request) -> Result<Self> {
        let main = RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::virtualize(&request.root, &request.entry)
                .context("the Typst entry must be inside the project root")?,
        )
        .intern();

        let downloader = match std::env::var_os("TYPST_CERT") {
            Some(cert) => SystemDownloader::with_cert_path("docshow-typst", cert.into()),
            None => SystemDownloader::new("docshow-typst"),
        };
        let packages = SystemPackages::from_parts(
            std::env::var_os("TYPST_PACKAGE_PATH")
                .map(FsPackages::new)
                .or_else(FsPackages::system_data),
            std::env::var_os("TYPST_PACKAGE_CACHE_PATH")
                .map(FsPackages::new)
                .or_else(FsPackages::system_cache),
            UniversePackages::new(downloader),
        );
        let now = match std::env::var("SOURCE_DATE_EPOCH") {
            Ok(time) => Time::fixed_timestamp(time.parse().context("invalid SOURCE_DATE_EPOCH")?)
                .map_err(|err| anyhow::anyhow!("invalid SOURCE_DATE_EPOCH: {err}"))?,
            Err(_) => Time::system(),
        };

        Ok(Self {
            main,
            library: LazyHash::new(Library::builder().build()),
            fonts: LazyLock::new(|| {
                let mut store = FontStore::new();
                if let Some(paths) = std::env::var_os("TYPST_FONT_PATHS") {
                    for path in std::env::split_paths(&paths) {
                        store.extend(fonts::scan(&path));
                    }
                }
                store.extend(fonts::system());
                store.extend(fonts::embedded());
                store
            }),
            files: FileStore::new(Files {
                project: FsRoot::new(request.root),
                packages,
                overlays: request
                    .overlays
                    .into_iter()
                    .map(|(path, text)| (path, Bytes::new(text.into_bytes())))
                    .collect(),
            }),
            now,
        })
    }

    fn diagnostic(&self, diagnostic: &SourceDiagnostic) -> String {
        if let Some(id) = diagnostic.span.id()
            && let Some(path) = self.files.loader().path(id)
            && let Ok(source) = self.source(id)
            && let Some(range) = self.range(diagnostic.span)
            && let Some(line) = source.lines().byte_to_line(range.start)
        {
            return format!("{}:{}: {}", path.display(), line + 1, diagnostic.message);
        }
        diagnostic.message.to_string()
    }
}

impl World for PreviewWorld {
    fn main(&self) -> FileId {
        self.main
    }

    fn library(&self) -> &LazyHash<Library> {
        &self.library
    }

    fn book(&self) -> &LazyHash<FontBook> {
        self.fonts.book()
    }

    fn source(&self, id: FileId) -> FileResult<Source> {
        self.files.source(id)
    }

    fn file(&self, id: FileId) -> FileResult<Bytes> {
        self.files.file(id)
    }

    fn font(&self, index: usize) -> Option<Font> {
        self.fonts.font(index)
    }

    fn today(&self, offset: Option<Duration>) -> Option<Datetime> {
        self.now.today(offset)
    }
}

struct AnchorCollector<'a> {
    world: &'a PreviewWorld,
    page: usize,
    size: Size,
    files: HashMap<FileId, (PathBuf, Source)>,
    ranges: HashMap<Span, Option<Range<usize>>>,
    seen: HashSet<(FileId, usize, i64)>,
    anchors: Vec<SourceAnchor>,
}

impl AnchorCollector<'_> {
    fn record(&mut self, span: Span, offset: u16, position: Point) {
        let Some(id) = span.id() else { return };
        if !matches!(id.root(), VirtualRoot::Project)
            || position.x.to_pt() < 0.0
            || position.y.to_pt() < 0.0
            || position.x > self.size.x
            || position.y > self.size.y
        {
            return;
        }

        let Some(range) = self
            .ranges
            .entry(span)
            .or_insert_with(|| self.world.range(span))
        else {
            return;
        };
        if let std::collections::hash_map::Entry::Vacant(entry) = self.files.entry(id) {
            let Some(path) = self.world.files.loader().path(id) else {
                return;
            };
            let Ok(source) = self.world.source(id) else {
                return;
            };
            entry.insert((path, source));
        }
        let (file, source) = &self.files[&id];
        let mut byte = range.end.min(range.start + usize::from(offset));
        while !source.text().is_char_boundary(byte) && byte > range.start {
            byte -= 1;
        }
        let Some(line) = source.lines().byte_to_line(byte) else {
            return;
        };
        let Some(line_start) = source.lines().line_to_byte(line) else {
            return;
        };
        let y = position.y.to_pt();
        // A source line can wrap or be included more than once on a page.
        // A single anchor per baseline is enough to follow vertical scrolling.
        if self.seen.insert((id, line, (y * 2.0).round() as i64)) {
            self.anchors.push(SourceAnchor {
                file: file.clone(),
                line: line + 1,
                col: byte - line_start + 1,
                page: self.page,
                y,
            });
        }
    }

    fn walk(&mut self, frame: &Frame, transform: Transform) {
        for (position, item) in frame.items() {
            match item {
                FrameItem::Group(group) => self.walk(
                    &group.frame,
                    transform
                        .pre_concat(Transform::translate(position.x, position.y))
                        .pre_concat(group.transform),
                ),
                FrameItem::Text(text) => {
                    let mut pen = *position;
                    for glyph in &text.glyphs {
                        self.record(glyph.span.0, glyph.span.1, pen.transform(transform));
                        pen.x += glyph.x_advance.at(text.size);
                        pen.y -= glyph.y_advance.at(text.size);
                    }
                }
                FrameItem::Image(_, _, span) | FrameItem::Shape(_, span) => {
                    self.record(*span, 0, position.transform(transform));
                }
                _ => {}
            }
        }
    }
}

fn compile(mut world: PreviewWorld, directory: &Path) -> Result<Report> {
    let mut report = Report::default();
    match typst::compile::<PagedDocument>(&world).output {
        Ok(document) => {
            let mut anchors = AnchorCollector {
                world: &world,
                page: 0,
                size: Size::zero(),
                files: HashMap::new(),
                ranges: HashMap::new(),
                seen: HashSet::new(),
                anchors: Vec::new(),
            };
            let svg_options = typst_svg::SvgOptions::default();
            for (index, page) in document.pages().iter().enumerate() {
                anchors.page = index + 1;
                anchors.size = page.frame.size();
                report.max_aspect_ratio = report
                    .max_aspect_ratio
                    .max(anchors.size.y.to_pt() / anchors.size.x.to_pt());
                anchors.seen.clear();
                anchors.walk(&page.frame, Transform::identity());
                let path = directory.join(format!("sheet-{}.svg", index + 1));
                std::fs::write(&path, typst_svg::svg(page, &svg_options))
                    .with_context(|| format!("writing {}", path.display()))?;
            }
            report.anchors = anchors.anchors;
        }
        Err(diagnostics) => {
            report.error = Some(
                diagnostics
                    .iter()
                    .map(|diagnostic| world.diagnostic(diagnostic))
                    .collect::<Vec<_>>()
                    .join("\n"),
            );
        }
    }

    let (files, dependencies) = world.files.dependencies();
    report
        .dependencies
        .extend(dependencies.filter_map(|id| files.path(id)));
    Ok(report)
}

fn main() -> Result<()> {
    let directory = std::env::args_os()
        .nth(1)
        .context("expected an output directory")?;
    let request = serde_json::from_reader(io::stdin().lock()).context("invalid preview request")?;
    let report = compile(PreviewWorld::new(request)?, Path::new(&directory))?;
    serde_json::to_writer(io::stdout().lock(), &report)?;
    Ok(())
}
