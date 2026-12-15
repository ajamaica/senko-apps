import UIKit

/// Taps, presses, handle drags (`CodeTextView`).
extension CodeTextView {
    // MARK: Gestures

    @objc func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        let wasFirst = isFirstResponder
        if !isFirstResponder { _ = becomeFirstResponder() }
        guard let position = closestPosition(to: point) as? CodeTextPosition else { return }
        let target = engine(position.pos)
        if let primary = selections.first, !primary.isCaret, primary.start <= target, target <= primary.end, wasFirst,
           markedAt == nil {
            editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
            return
        }
        // A composition is committed where it was; the tap's position is read after it, in the new text.
        let committed = markedAt != nil
        commitMarkedText()
        let after = committed ? (closestPosition(to: point) as? CodeTextPosition).map { engine($0.pos) } ?? target : target
        inputDelegate?.selectionWillChange(self)
        if gesture.modifierFlags.contains(.alternate), !readOnly {
            // ⌥-click adds a caret; the primary stays first.
            if !selections.contains(CodeSel(caret: after)) { selections.append(CodeSel(caret: after)) }
        } else {
            selections = [CodeSel(caret: after)]
        }
        inputDelegate?.selectionDidChange(self)
    }

    @objc func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if !isFirstResponder { _ = becomeFirstResponder() }
        commitMarkedText()
        guard let position = closestPosition(to: gesture.location(in: self)), selectWord(at: position) else { return }
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: gesture.location(in: self)))
    }

    /// Double tap: selects the word at `position` (the system tokenizer's). False when there is no word there.
    @discardableResult
    func selectWord(at position: UITextPosition) -> Bool {
        let word = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward))
        guard let word else { return false }
        selectedTextRange = word
        return true
    }

    @objc func pressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        if !isFirstResponder { _ = becomeFirstResponder() }
        let point = gesture.location(in: self)
        commitMarkedText()
        if selections.first?.isCaret ?? true, let position = closestPosition(to: point) as? CodeTextPosition {
            inputDelegate?.selectionWillChange(self)
            selections = [CodeSel(caret: engine(position.pos))]
            inputDelegate?.selectionDidChange(self)
        }
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }


    @objc func draggedHandle(_ gesture: UIPanGestureRecognizer) {
        guard let primary = selections.first, let position = closestPosition(to: gesture.location(in: self)) as? CodeTextPosition
        else { return }
        switch gesture.state {
        case .began:
            isScrollEnabled = false
            dragAnchor = draggingStart ? primary.end : primary.start
        case .changed:
            moveHandle(to: engine(position.pos))
        default:
            isScrollEnabled = true
            dragAnchor = nil
        }
    }

    /// A handle drag's step: the selection runs from the end fixed when the drag began to `moved` (tests drive it).
    func moveHandle(to moved: CodePos) {
        guard let fixed = dragAnchor else { return }
        inputDelegate?.selectionWillChange(self)
        selections = [CodeSel(anchor: fixed, head: moved)]
        inputDelegate?.selectionDidChange(self)
    }

    /// Starts a handle drag on the selection's start (`fromStart`) or end, as a touch on that handle does (tests).
    func beginHandleDrag(fromStart: Bool) {
        guard let primary = selections.first else { return }
        draggingStart = fromStart
        dragAnchor = fromStart ? primary.end : primary.start
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === handleDrag else { return super.gestureRecognizerShouldBegin(gesture) }
        guard let primary = selections.first, !primary.isCaret else { return false }
        let point = gesture.location(in: self)
        let start = caretRect(at: display(primary.start)), end = caretRect(at: display(primary.end))
        let reach: CGFloat = 24
        if start.insetBy(dx: -reach, dy: -reach).contains(point) { draggingStart = true; return true }
        if end.insetBy(dx: -reach, dy: -reach).contains(point) { draggingStart = false; return true }
        return false
    }
}

/// The edit menu (`editMenu`): the system's items, then Ask Senko while text is selected and the project's chat can take
/// it (`CodeCommands.canRun(.askSenko)`), with the ember Senko mark.
extension CodeTextView: UIEditMenuInteractionDelegate {
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        UIMenu(children: suggestedActions + codeMenuItems() + askSenkoMenuItems())
    }

    /// The language-server commands the editor's menu offers (Phase 5: definition, references, rename, code actions,
    /// format), each the person's own; listed when it can run here (with no running server it says so when chosen).
    func codeMenuItems() -> [UIMenuElement] {
        guard let host = commandHost else { return [] }
        let ids: [CodeCommandID] = [.goToDefinition, .findReferences, .rename, .codeActions, .formatDocument]
        return ids.filter { host.canRun($0) }.map { id in
            let action = UIAction(title: CodeShortcuts.title(id), image: UIImage(systemName: CodeCommandPalette.symbol(id))) { [weak host] _ in
                host?.run(id)
            }
            action.accessibilityIdentifier = "code.editor.menu.\(id.rawValue)"
            return action
        }
    }

    /// Ask Senko, or nothing with a caret or no chat (tests read it).
    func askSenkoMenuItems() -> [UIMenuElement] {
        guard let host = commandHost, selections.contains(where: { !$0.isCaret }), host.canRun(.askSenko) else { return [] }
        let ask = UIAction(title: AppLocalized("Ask Senko"), image: SenkoMark.uiImage(size: .control)) { [weak host] _ in
            host?.run(.askSenko)
        }
        ask.accessibilityIdentifier = "code.editor.menu.askSenko"
        return [ask]
    }

    /// The pointer moved, rested or left: after `pointerRest` at one place the Info card shows there; moving on closes a
    /// card it showed.
    @objc func pointerMoved(_ gesture: UIHoverGestureRecognizer) {
        pointerRestWork?.cancel()
        pointerRestWork = nil
        switch gesture.state {
        case .began, .changed:
            let point = gesture.location(in: self)
            guard point.x >= contentOffset.x + gutterWidth, let found = closestPosition(to: point) as? CodeTextPosition else {
                onPointer?(nil, false)
                return
            }
            let pos = engine(found.pos)
            onPointer?(pos, false)
            let work = DispatchWorkItem { [weak self] in self?.onPointer?(pos, true) }
            pointerRestWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.pointerRest, execute: work)
        default:
            onPointer?(nil, false)
        }
    }
}
