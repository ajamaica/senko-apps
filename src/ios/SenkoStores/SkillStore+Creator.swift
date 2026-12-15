import Foundation

extension SkillStore {
    /// The built-in guide to writing skills (id `skill-creator`). Its version
    /// must match `bundledCreatorVersion`; raising both reinstalls it.
    nonisolated static let creatorDocument = """
        ---
        name: skill-creator
        version: 2.1.0
        description: Write or improve a Senko skill. Use when the user wants to capture a workflow, a checklist or domain knowledge as a reusable skill, or to fix a skill that doesn't trigger or misbehaves.
        ---

        # Writing a skill

        A skill is a folder in `/var/senko/skills/<id>/` with a `SKILL.md` and,
        when useful, supporting files (`scripts/`, `references/`, `assets/`).
        Senko lists every enabled skill's name and description in the prompt;
        the body is only read when the skill is used. Write for that.

        ## 1. Agree on the job

        Before writing, confirm with the user:
        - what the skill should accomplish, with one or two concrete requests
          that should use it;
        - what a good result looks like;
        - anything it must never do.

        ## 2. Frontmatter

        Start `SKILL.md` with:

        ```
        ---
        name: short-hyphenated-name
        version: 1.0.0
        description: What it does and when to use it, in one or two sentences.
        ---
        ```

        - The name becomes the folder id: lowercase words joined by hyphens.
        - The description decides when the skill gets picked. Say what it does
          and name the situations, file types or phrases that call for it.
          Keep it under 200 characters; longer text is cut in the prompt.
        - Raise the version when you change the skill.

        ## 3. Body

        - Lead with the steps, in order, as short imperative lines.
        - Give exact commands, paths and formats rather than describing them.
        - Put long reference material in `references/` and say when to read it.
        - Put repeatable logic in `scripts/` and call it, instead of retyping it.
        - Note the failure cases you know about and what to do in each.
        - Keep the body short enough to read in one pass.

        ## 4. Save and check

        1. Write the folder with `file_write` (it is visible in the Files app).
        2. Read `SKILL.md` back and check the frontmatter parses: the `---`
           fences, `name`, `description` and `version`.
        3. Run any scripts once in the shell.
        4. Try one of the example requests and refine the skill from what you
           see. Tell the user where the skill lives and how to switch it off.

        ## Editing an existing skill

        Read the whole folder first, keep the folder name, change what the user
        asked for, and raise the version.
        """
}
