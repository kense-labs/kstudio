import std;
import kstudio from "..";
import kstudio.src.infrastructure.open_vsx;

fn main() {
    assert(open_vsx::is_allowed_url("https://open-vsx.org/api/demo/ext/file/demo.vsix"));
    assert(open_vsx::is_allowed_url("http://127.0.0.1:43123/resource"));
    assert(!open_vsx::is_allowed_url("http://open-vsx.org/api/demo/ext/file/demo.vsix"));
    assert(open_vsx::is_allowed_url("https://evil.example/resource"));
    assert(!open_vsx::is_allowed_url("http://evil.example/resource"));
    var items: open_vsx::GalleryItem[>..] = [];
    var total: i64 = 0;
    var err: u8[>..] = [];
    assert(open_vsx::parse_gallery_response(
        "{\"results\":[{\"extensions\":[{\"extensionId\":\"demo\",\"extensionName\":\"sample\",\"displayName\":\"Sample\",\"shortDescription\":\"Demo\",\"publisher\":{\"publisherName\":\"kense\",\"displayName\":\"Kense\"},\"categories\":[\"Themes\"],\"versions\":[{\"version\":\"1.2.3\",\"files\":[{\"assetType\":\"Microsoft.VisualStudio.Services.VSIXPackage\",\"source\":\"https://open-vsx.org/demo.vsix\"}]}]}],\"resultMetadata\":[{\"metadataType\":\"ResultCount\",\"metadataItems\":[{\"name\":\"TotalCount\",\"count\":1}]}]}]}", items, total, err));
    assert(items.len == 1 && total == 1);
    assert(items[0].id[..] == "kense.sample" && items[0].version[..] == "1.2.3");
    assert(items[0].vsix_url[..] == "https://open-vsx.org/demo.vsix");
    write_stdout("PASS pure K Open VSX resource URL policy and gallery metadata parsing\n");
}
