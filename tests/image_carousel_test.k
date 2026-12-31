import std;
import kstudio from "..";
import kstudio.src.domain.image_carousel;

fn main() {
    var st = image_carousel::State { .. };
    assert(image_carousel::add_image(st, "/tmp/one.png", "one"));
    assert(image_carousel::add_image(st, "/tmp/two.png", "two"));
    assert(st.open && st.selected == 0 && st.images.len == 2);
    assert(image_carousel::next(st) && st.selected == 1);
    assert(image_carousel::next(st) && st.selected == 0);
    assert(image_carousel::previous(st) && st.selected == 1);
    assert(image_carousel::select(st, 0) && !image_carousel::select(st, 2));
    assert(image_carousel::zoom(st, -200) == 25 && image_carousel::zoom(st, 1000) == 400);
    image_carousel::reset(st);
    assert(!st.open && st.images.len == 0 && !image_carousel::next(st));
    print("PASS bounded image carousel selection, wrapping navigation and zoom limits\n");
}
