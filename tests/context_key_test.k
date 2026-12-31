import std;
import kstudio from "..";
import kstudio.src.domain.context_key;

fn main() {
    var ctx = context_key::WorkbenchContext {
        editor_text_focus: true,
        editor_lang_id: "typescript",
        resource_ext: ".tsx",
        active_viewlet: "explorer",
        ..
    };
    assert(context_key::eval_when(ctx, "editorTextFocus && editorLangId == 'typescript'"));
    assert(context_key::eval_when(ctx, "editorLangId =~ 'type.*'"));
    assert(context_key::eval_when(ctx, "editorLangId in javascript,typescript"));
    assert(!context_key::eval_when(ctx, "editorLangId not in javascript,typescript"));
    assert(context_key::eval_when(ctx, "editorTextFocus == true"));
    assert(context_key::eval_when(ctx, "editorTextFocus != false"));
    assert(context_key::eval_when(ctx, "(editorTextFocus && resourceExtname == '.tsx')"));
    assert(context_key::eval_when(ctx, "(editorTextFocus)&&(resourceExtname == '.tsx')"));
    assert(!context_key::eval_when(ctx, "editorLangId =~ 'python'"));
    assert(context_key::context_regex_match("typescript", ""));
    assert(!context_key::context_list_contains("typescript", ""));
    print("PASS context key equality, regex, membership and parentheses\n");
}
