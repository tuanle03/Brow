//
//  QuestionCardView.swift
//  Brow
//
//  Claude's own questions: each with its options and room for another answer.
//  Hands back a map from question text to answer, which is what Claude Code
//  expects.
//

import SwiftUI

struct QuestionCardView: View {
    var prompt: QuestionPrompt
    var model: AIAppModel = .shared
    var onAnswer: ([String: String]) -> Void

    /// Selected option IDs, keyed by question index. A `Set` so
    /// `multiSelect` questions can hold more than one; single-select
    /// questions just replace the set's one member on each tap.
    @State private var selections: [Int: Set<String>] = [:]
    /// Freeform text, keyed by `"<questionIndex>-<optionID>"`.
    @State private var freeformTexts: [String: String] = [:]

    private var questions: [QuestionPromptItem] { prompt.questions }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(prompt.title.isEmpty ? "Question" : prompt.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(IslandStatus.waitingForAnswer)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                questionRow(index: index, question: question)
            }

            Button("Submit") { submit() }
                .buttonStyle(IslandActionButtonStyle(kind: canSubmit ? .primary : .secondary, expands: true))
                .disabled(!canSubmit)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Per-question row

    @ViewBuilder
    private func questionRow(index: Int, question: QuestionPromptItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if questions.count > 1, !question.header.isEmpty {
                Text(question.header)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(V6Palette.paper.opacity(0.5))
            }

            // The card title above already shows this text in the common
            // single-question case where `prompt.title == question.question`
            // — don't repeat it as a second, redundant label.
            if !isRedundantWithTitle(question) {
                Text(question.question)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(V6Palette.paper.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(question.options) { option in
                    optionRow(index: index, question: question, option: option)
                }
            }
        }
    }

    /// True when this is the only question and its text matches the card's
    /// title, so the title above already conveys it.
    private func isRedundantWithTitle(_ question: QuestionPromptItem) -> Bool {
        questions.count == 1 && prompt.title == question.question
    }

    // MARK: - Option row

    @ViewBuilder
    private func optionRow(index: Int, question: QuestionPromptItem, option: QuestionOption) -> some View {
        let isSelected = selections[index]?.contains(option.id) ?? false

        VStack(alignment: .leading, spacing: 0) {
            Button {
                toggle(index: index, option: option, multiSelect: question.multiSelect)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.label)
                            .font(.system(size: 12.2, weight: .medium))
                            .foregroundStyle(V6Palette.paper.opacity(isSelected ? 1 : 0.78))

                        if !option.description.isEmpty {
                            Text(option.description)
                                .font(.system(size: 10.5))
                                .foregroundStyle(V6Palette.paper.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(IslandStatus.completed)
                    }
                }
                .contentShape(Rectangle())
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
            }
            .buttonStyle(.plain)

            if option.allowsFreeform, isSelected {
                IslandTextField(
                    placeholder: "Type your answer", text: freeformBinding(index: index, option: option),
                    model: model, takesFocus: true, onSubmit: { if canSubmit { submit() } }
                )
                .padding([.horizontal, .bottom], 6)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? V6Palette.paper.opacity(0.1) : Color.white.opacity(0.03))
        )
    }

    // MARK: - Selection state

    private func toggle(index: Int, option: QuestionOption, multiSelect: Bool) {
        var set = selections[index] ?? []
        if set.contains(option.id) {
            set.remove(option.id)
        } else {
            if !multiSelect { set.removeAll() }
            set.insert(option.id)
        }
        selections[index] = set
    }

    private func freeformBinding(index: Int, option: QuestionOption) -> Binding<String> {
        let key = freeformKey(index: index, optionID: option.id)
        return Binding(
            get: { freeformTexts[key] ?? "" },
            set: { freeformTexts[key] = $0 }
        )
    }

    private func freeformKey(index: Int, optionID: String) -> String { "\(index)-\(optionID)" }

    private var canSubmit: Bool {
        guard !questions.isEmpty else { return false }
        return questions.indices.allSatisfy { !(selections[$0]?.isEmpty ?? true) }
    }

    // MARK: - Submit

    private func submit() {
        var answers: [String: String] = [:]

        for (index, question) in questions.enumerated() {
            let selectedIDs = selections[index] ?? []
            guard !selectedIDs.isEmpty else { continue }

            let values = question.options
                .filter { selectedIDs.contains($0.id) }
                .map { option -> String in
                    guard option.allowsFreeform else { return option.label }
                    let typed = freeformTexts[freeformKey(index: index, optionID: option.id)] ?? ""
                    return typed.isEmpty ? option.label : typed
                }

            answers[question.question] = values.joined(separator: ", ")
        }

        onAnswer(answers)
    }
}

// MARK: - Previews

#Preview {
    QuestionCardView(
        prompt: QuestionPrompt(
            title: "Which package manager?",
            questions: [
                QuestionPromptItem(
                    question: "Which package manager should I use?",
                    header: "Answer needed",
                    options: [
                        QuestionOption(label: "npm", description: "Node's default"),
                        QuestionOption(label: "pnpm", description: "Faster, disk-efficient"),
                        QuestionOption(label: "Other", allowsFreeform: true),
                    ]
                ),
            ]
        ),
        onAnswer: { _ in }
    )
    .frame(width: 560)
    .background(V6Palette.ink)
}
