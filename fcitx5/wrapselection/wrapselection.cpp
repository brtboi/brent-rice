// Wrap selection: with text selected in a text field, typing ( [ { " ' `
// wraps the selection in the pair, like an IDE: "word" → "(word)". With
// nothing selected (or in a field that doesn't tell us its text, like a
// terminal, or a password field) the key goes through as usual.
//
// An fcitx5 add-on: fcitx5 sees every key typed into a text field, and the
// field's text around the cursor with its selection (Wayland's
// surrounding text), which is how this knows what's selected. Built and
// installed by build.sh; fcitx5 finds it through FCITX_ADDON_DIRS
// (niri/config.kdl).
#include <fcitx-utils/key.h>
#include <fcitx-utils/utf8.h>
#include <fcitx/addonfactory.h>
#include <fcitx/addoninstance.h>
#include <fcitx/addonmanager.h>
#include <fcitx/event.h>
#include <fcitx/inputcontext.h>
#include <fcitx/inputpanel.h>
#include <fcitx/instance.h>
#include <fcitx/surroundingtext.h>

#include <algorithm>
#include <memory>
#include <string>

namespace {

using namespace fcitx;

// The closing half for an opening key, or nullptr.
const char *closer(KeySym sym, const char **open) {
    switch (sym) {
    case FcitxKey_parenleft: *open = "("; return ")";
    case FcitxKey_bracketleft: *open = "["; return "]";
    case FcitxKey_braceleft: *open = "{"; return "}";
    case FcitxKey_quotedbl: *open = "\""; return "\"";
    case FcitxKey_apostrophe: *open = "'"; return "'";
    case FcitxKey_grave: *open = "`"; return "`";
    default: return nullptr;
    }
}

class WrapSelection : public AddonInstance {
public:
    explicit WrapSelection(Instance *instance) {
        handler_ = instance->watchEvent(
            EventType::InputContextKeyEvent, EventWatcherPhase::PreInputMethod,
            [](Event &event) {
                auto &ke = static_cast<KeyEvent &>(event);
                if (ke.isRelease()) return;
                const Key key = ke.key();
                // Shift is fine (it's how you type ( and "); anything
                // else is a shortcut.
                const auto st = key.states();
                if (st.test(KeyState::Ctrl) || st.test(KeyState::Alt) ||
                    st.test(KeyState::Super) || st.test(KeyState::Super2) ||
                    st.test(KeyState::Hyper))
                    return;
                const char *open = nullptr;
                const char *close = closer(key.sym(), &open);
                if (!close) return;

                auto *ic = ke.inputContext();
                const auto caps = ic->capabilityFlags();
                if (!caps.test(CapabilityFlag::SurroundingText) ||
                    caps.test(CapabilityFlag::Password))
                    return;
                // Mid-composition (pinyin letters not yet turned into
                // characters): leave it to the input method.
                if (!ic->inputPanel().clientPreedit().toString().empty() ||
                    !ic->inputPanel().preedit().toString().empty())
                    return;

                const auto &sur = ic->surroundingText();
                if (!sur.isValid()) return;
                const unsigned from = std::min(sur.cursor(), sur.anchor());
                const unsigned to = std::max(sur.cursor(), sur.anchor());
                if (from == to) return;
                const std::string &text = sur.text();
                // Apps send only part of a long text: the whole selection
                // has to be in it.
                if (to > utf8::length(text)) return;
                auto b = utf8::nextNChar(text.begin(), from);
                auto e = utf8::nextNChar(b, to - from);
                const std::string sel(b, e);
                if (sel.empty()) return;

                // Committed text replaces the selection, like typing.
                ic->commitString(std::string(open) + sel + close);
                ke.filterAndAccept();
            });
    }

private:
    std::unique_ptr<HandlerTableEntry<EventHandler>> handler_;
};

class WrapSelectionFactory : public AddonFactory {
public:
    AddonInstance *create(AddonManager *manager) override {
        return new WrapSelection(manager->instance());
    }
};

} // namespace

FCITX_ADDON_FACTORY(WrapSelectionFactory);
