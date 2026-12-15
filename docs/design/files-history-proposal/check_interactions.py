"""Regression checks for names and folder transfers in the browser proposal."""
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parent


def main():
    with sync_playwright() as p:
        browser = p.chromium.launch(channel="chrome")
        page = browser.new_page(viewport={"width": 1100, "height": 1350})
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        files, history = page.locator("#files"), page.locator("#history")

        def reset():
            page.goto((ROOT / "index.html").as_uri())

        def file_action(name, action):
            files.get_by_role("button", name="Actions for " + name, exact=True).click()
            files.get_by_role("button", name=action, exact=True).click()

        # A full group name survives creating it, assigning another chat, and filtering.
        reset()
        history.get_by_role("button", name="Open Give the studio a home", exact=True).click(button="right")
        history.get_by_role("button", name="Move to group…", exact=True).click()
        history.get_by_role("textbox", name="Group name", exact=True).fill('A|B|C & "D"')
        history.get_by_role("button", name="Create", exact=True).click()
        history.get_by_role("button", name="All", exact=True).click()
        history.get_by_role("button", name="Open A budget that adds up", exact=True).click(button="right")
        history.get_by_role("button", name="Move to group…", exact=True).click()
        history.locator(".group-choice").filter(has_text='A|B|C & "D"').click()
        history.get_by_role("button", name='A|B|C & "D"', exact=True).click()
        expect(history.locator(".chat-row")).to_have_count(2)

        # Copying a folder into its own descendant copies the finite original tree.
        reset()
        files.locator(".breadcrumbs").get_by_role("button", name="var", exact=True).click()
        file_action("senko", "Copy to…")
        files.get_by_role("dialog").get_by_role("button", name="Exports", exact=True).click()
        files.get_by_role("button", name="Open senko", exact=True).click()
        files.get_by_role("button", name="Open Exports", exact=True).click()
        files.get_by_role("button", name="Open senko", exact=True).click()
        files.get_by_role("button", name="Open References", exact=True).click()
        for name in ("Studio notes.docx", "Palette.png", "Launch plan.xlsx"):
            expect(files.get_by_role("button", name="Open " + name, exact=True)).to_be_visible()
        assert files.locator(".breadcrumbs button").all_text_contents() == ["/", "var", "senko", "Exports", "senko", "References"]
        assert page.evaluate("state.files.length") == 25
        assert page.evaluate("new Set(state.files.map(f=>f.id)).size") == 25

        # Both picker and commit handler reject a source or its descendants for moves.
        reset()
        files.locator(".breadcrumbs").get_by_role("button", name="var", exact=True).click()
        file_action("senko", "Move to…")
        dialog = files.get_by_role("dialog")
        for name in ("senko", "References", "Exports"):
            expect(dialog.get_by_role("button", name=name, exact=True)).to_have_count(0)
        for destination in ("root", "references", "exports"):
            # Simulate a stale destination selection without bypassing the action handler.
            page.evaluate("""id => {
                const button=document.createElement('button');
                button.dataset.action='transfer-destination';button.dataset.id=id;
                document.querySelector('#files').append(button);button.click();button.remove();
            }""", destination)
            assert page.evaluate("state.files.find(f=>f.id==='root').parent") == "var"
        files.get_by_role("button", name="Close panel", exact=True).click()
        expect(files.get_by_role("button", name="Open senko", exact=True)).to_be_visible()

        # Moved folders retain contents and use their current ancestry everywhere.
        reset()
        file_action("References", "Move to…")
        files.get_by_role("dialog").get_by_role("button", name="Exports", exact=True).click()
        files.get_by_role("button", name="Open Exports", exact=True).click()
        files.get_by_role("button", name="Open References", exact=True).click()
        assert files.locator(".breadcrumbs button").all_text_contents() == ["/", "var", "senko", "Exports", "References"]
        expect(files.get_by_role("button", name="Open Palette.png", exact=True)).to_be_visible()
        files.get_by_role("button", name="File options", exact=True).click()
        files.get_by_role("button", name="Go to parent folder", exact=True).click()
        assert files.locator(".breadcrumbs button").all_text_contents() == ["/", "var", "senko", "Exports"]
        expect(files.get_by_role("button", name="Open References", exact=True)).to_be_visible()
        assert not errors, errors
        browser.close()
    print("PASS: delimiter-bearing group names, recursive folder copy, cycle rejection, moved-folder breadcrumbs and parent navigation.")


if __name__ == "__main__":
    main()
