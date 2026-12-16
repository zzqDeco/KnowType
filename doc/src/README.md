# Source Notes

This directory contains short notes for important source files and subsystems.
The notes record ownership boundaries, invariants, and testing concerns that are
easy to lose during branch work. They are not a replacement for the source code.

The directory layout mirrors the repository layout. Put notes for Swift package
targets under `Sources/<target>/`, and notes for local shell tooling under
`scripts/`. Use [the source note template](../templates/source-note.template.md)
when adding a new note.

Source notes are required for public contracts, cross-module boundaries,
InputMethodKit or AppKit seams, provider adapters, persistence formats, scripts,
and files with non-obvious privacy or prefix-lock behavior. They are not
required for every test file.

## Sources/KnowTypeCore

- [Overview](Sources/KnowTypeCore/README.plan.md)
- [InputDebugDiagnostics](Sources/KnowTypeCore/InputDebugDiagnostics.plan.md)
- [InputMethodRuntimePreferences](Sources/KnowTypeCore/InputMethodRuntimePreferences.plan.md)
- [InputModePreferences](Sources/KnowTypeCore/InputModePreferences.plan.md)
- [InputModeStateMachine](Sources/KnowTypeCore/InputModeStateMachine.plan.md)
- [Models](Sources/KnowTypeCore/Models.plan.md)
- [PrefixContinuationEngine](Sources/KnowTypeCore/PrefixContinuationEngine.plan.md)
- [TextProtection](Sources/KnowTypeCore/TextProtection.plan.md)

## Sources/KnowTypeProviders

- [Overview](Sources/KnowTypeProviders/README.plan.md)
- [AnthropicMessagesProvider](Sources/KnowTypeProviders/AnthropicMessagesProvider.plan.md)
- [CustomHTTPProvider](Sources/KnowTypeProviders/CustomHTTPProvider.plan.md)
- [GeminiNativeProvider](Sources/KnowTypeProviders/GeminiNativeProvider.plan.md)
- [HTTPClient](Sources/KnowTypeProviders/HTTPClient.plan.md)
- [JSONValueTyping](Sources/KnowTypeProviders/JSONValueTyping.plan.md)
- [KeychainSecretStore](Sources/KnowTypeProviders/KeychainSecretStore.plan.md)
- [LLMOutputContract](Sources/KnowTypeProviders/LLMOutputContract.plan.md)
- [Local OpenAI-Compatible Provider Runtime](Sources/KnowTypeProviders/provider-runtime-local.plan.md)
- [OllamaNativeProvider](Sources/KnowTypeProviders/OllamaNativeProvider.plan.md)
- [OpenAIChatProvider](Sources/KnowTypeProviders/OpenAIChatProvider.plan.md)
- [OpenAIResponsesProvider](Sources/KnowTypeProviders/OpenAIResponsesProvider.plan.md)
- [PromptBuilder](Sources/KnowTypeProviders/PromptBuilder.plan.md)
- [ProviderConfiguration](Sources/KnowTypeProviders/ProviderConfiguration.plan.md)
- [ProviderConnectionDiagnostic](Sources/KnowTypeProviders/ProviderConnectionDiagnostic.plan.md)
- [ProviderCredentialFingerprint](Sources/KnowTypeProviders/ProviderCredentialFingerprint.plan.md)
- [ProviderEndpointURLPolicy](Sources/KnowTypeProviders/ProviderEndpointURLPolicy.plan.md)
- [ProviderModelDiscovery](Sources/KnowTypeProviders/ProviderModelDiscovery.plan.md)
- [ProviderProfile](Sources/KnowTypeProviders/ProviderProfile.plan.md)
- [ProviderProfileTemplates](Sources/KnowTypeProviders/ProviderProfileTemplates.plan.md)
- [ProviderRuntimeLoader](Sources/KnowTypeProviders/ProviderRuntimeLoader.plan.md)
- [StructuredResponseNormalizer](Sources/KnowTypeProviders/StructuredResponseNormalizer.plan.md)

## Sources/KnowTypeAI

The AI runtime notes also cover the shared UTF-8 request budgets, provider gate,
and read-only diagnostics snapshot used by recommendation, Context Digest,
Settings UI, and CLI diagnostics.

- [Overview](Sources/KnowTypeAI/README.plan.md)
- [AIStoragePrimitives](Sources/KnowTypeAI/AIStoragePrimitives.plan.md)
- [AIRecommendationRuntime](Sources/KnowTypeAI/AIRecommendationRuntime.plan.md)
- [AIContextMemoryRuntime](Sources/KnowTypeAI/AIContextMemoryRuntime.plan.md)
- [TypingEventStore](Sources/KnowTypeAI/TypingEventStore.plan.md)
- [ProviderRequestGate](Sources/KnowTypeAI/ProviderRequestGate.plan.md)
- [ProviderRuntimeRegistry](Sources/KnowTypeAI/ProviderRuntimeRegistry.plan.md)
- [AIAcceptedLearning](Sources/KnowTypeAI/AIAcceptedLearning.plan.md)
- [AIDocumentStores](Sources/KnowTypeAI/AIDocumentStores.plan.md)
- [InstallationDiagnosticsSnapshot](Sources/KnowTypeAI/InstallationDiagnosticsSnapshot.plan.md)
- [LexicalContext](Sources/KnowTypeAI/LexicalContext.plan.md)
- [RimeUserDBLexicalProfile](Sources/KnowTypeAI/RimeUserDBLexicalProfile.plan.md)

## Sources/KnowTypeInputMethod

- [Overview](Sources/KnowTypeInputMethod/README.plan.md)
- [CandidateAnchorPolicy](Sources/KnowTypeInputMethod/CandidateAnchorPolicy.plan.md)
- [CandidateAnchorResolver](Sources/KnowTypeInputMethod/CandidateAnchorResolver.plan.md)
- [CandidatePanelAppearance](Sources/KnowTypeInputMethod/CandidatePanelAppearance.plan.md)
- [CandidatePanelLayoutEngine](Sources/KnowTypeInputMethod/CandidatePanelLayoutEngine.plan.md)
- [CandidatePanelRenderer](Sources/KnowTypeInputMethod/CandidatePanelRenderer.plan.md)
- [CandidatePanelRowBuilder](Sources/KnowTypeInputMethod/CandidatePanelRowBuilder.plan.md)
- [CandidatePanelState](Sources/KnowTypeInputMethod/CandidatePanelState.plan.md)
- [CandidatePanelWindowController](Sources/KnowTypeInputMethod/CandidatePanelWindowController.plan.md)
- [InputAIAcceptanceRuntime](Sources/KnowTypeInputMethod/InputAIAcceptanceRuntime.plan.md)
- [InputAIRecommendationRuntime](Sources/KnowTypeInputMethod/InputAIRecommendationRuntime.plan.md)
- [InputAIRecommendationSchedulePolicy](Sources/KnowTypeInputMethod/InputAIRecommendationSchedulePolicy.plan.md)
- [InputActiveSessionRuntime](Sources/KnowTypeInputMethod/InputActiveSessionRuntime.plan.md)
- [InputActions](Sources/KnowTypeInputMethod/InputActions.plan.md)
- [InputCandidatePanelPublicationRuntime](Sources/KnowTypeInputMethod/InputCandidatePanelPublicationRuntime.plan.md)
- [InputCandidateListBuilder](Sources/KnowTypeInputMethod/InputCandidateListBuilder.plan.md)
- [InputCommitApplicationRuntime](Sources/KnowTypeInputMethod/InputCommitApplicationRuntime.plan.md)
- [InputCommitDecisionRuntime](Sources/KnowTypeInputMethod/InputCommitDecisionRuntime.plan.md)
- [InputCommitResultPolicy](Sources/KnowTypeInputMethod/InputCommitResultPolicy.plan.md)
- [InputClientCompatibilityPolicy](Sources/KnowTypeInputMethod/InputClientCompatibilityPolicy.plan.md)
- [InputClientCompositionWriter](Sources/KnowTypeInputMethod/InputClientCompositionWriter.plan.md)
- [InputClientWriteCoordinator](Sources/KnowTypeInputMethod/InputClientWriteCoordinator.plan.md)
- [HostCompatibilityProfile](Sources/KnowTypeInputMethod/HostCompatibilityProfile.plan.md)
- [InputCompositionLifecycleRuntime](Sources/KnowTypeInputMethod/InputCompositionLifecycleRuntime.plan.md)
- [InputCompositionStateRuntime](Sources/KnowTypeInputMethod/InputCompositionStateRuntime.plan.md)
- [InputLexicalCommitRuntime](Sources/KnowTypeInputMethod/InputLexicalCommitRuntime.plan.md)
- [InputNativeCandidateNavigationRuntime](Sources/KnowTypeInputMethod/InputNativeCandidateNavigationRuntime.plan.md)
- [InputSuggestionStateRuntime](Sources/KnowTypeInputMethod/InputSuggestionStateRuntime.plan.md)
- [InputTurnSequenceValidator](Sources/KnowTypeInputMethod/InputTurnSequenceValidator.plan.md)
- [InputTurnSequencingRuntime](Sources/KnowTypeInputMethod/InputTurnSequencingRuntime.plan.md)
- [InputController](Sources/KnowTypeInputMethod/InputController.plan.md)
- [InputControllerCoordinator](Sources/KnowTypeInputMethod/InputControllerCoordinator.plan.md)
- [InputControllerHostClientSeams](Sources/KnowTypeInputMethod/InputControllerHostClientSeams.plan.md)
- [InputPunctuationContextResolver](Sources/KnowTypeInputMethod/InputPunctuationContextResolver.plan.md)
- [InputSelectionHistoryRuntime](Sources/KnowTypeInputMethod/InputSelectionHistoryRuntime.plan.md)
- [InputRuntimeBoundaries](Sources/KnowTypeInputMethod/InputRuntimeBoundaries.plan.md)
- [InputKeyCommandMapper](Sources/KnowTypeInputMethod/InputKeyCommandMapper.plan.md)
- [InputMethodMenuBuilder](Sources/KnowTypeInputMethod/InputMethodMenuBuilder.plan.md)
- [ProcessInputModeStateRuntime](Sources/KnowTypeInputMethod/ProcessInputModeStateRuntime.plan.md)
- [InputMethodHost](Sources/KnowTypeInputMethod/InputMethodHost.plan.md)
- [InputSymbolMode](Sources/KnowTypeInputMethod/InputSymbolMode.plan.md)
- [InputTaskSupervisor](Sources/KnowTypeInputMethod/InputTaskSupervisor.plan.md)
- [KnowTypePreferencesWindowController](Sources/KnowTypeInputMethod/KnowTypePreferencesWindowController.plan.md)
- [LexicalProfileRuntime](Sources/KnowTypeInputMethod/LexicalProfileRuntime.plan.md)
- [NSRangeSafety](Sources/KnowTypeInputMethod/NSRangeSafety.plan.md)
- [RimeConversionEngine](Sources/KnowTypeInputMethod/RimeConversionEngine.plan.md)
- [RimeMaintenanceService](Sources/KnowTypeInputMethod/RimeMaintenanceService.plan.md)
- [SuggestionPublicationGuard](Sources/KnowTypeInputMethod/SuggestionPublicationGuard.plan.md)
- [SuggestionRefreshPolicy](Sources/KnowTypeInputMethod/SuggestionRefreshPolicy.plan.md)
- [UserSelectionHistoryStore](Sources/KnowTypeInputMethod/UserSelectionHistoryStore.plan.md)

## App And Tool Targets

- [KnowTypeDemo](Sources/KnowTypeDemo/README.plan.md)
- [KnowTypeDiagnosticsTool](Sources/KnowTypeDiagnosticsTool/README.plan.md)
- [KnowTypeInputMethodApp](Sources/KnowTypeInputMethodApp/README.plan.md)
- [KnowTypeInputSourceSupport shared IDs, startup policy, and TIS/LaunchServices helpers](Sources/KnowTypeInputSourceSupport/README.plan.md)
- [KnowTypePreferencePlistSupport](Sources/KnowTypeInputSourceSupport/KnowTypePreferencePlistSupport.plan.md)
- [KnowTypeInputSourceTool](Sources/KnowTypeInputSourceTool/README.plan.md)
- [KnowTypeSettingsApp](Sources/KnowTypeSettingsApp/KnowTypeSettingsApp.plan.md)

## Sources/KnowTypeSettingsUI

- [Overview](Sources/KnowTypeSettingsUI/README.plan.md)
- [DebugInstallGuidance](Sources/KnowTypeSettingsUI/DebugInstallGuidance.plan.md)
- [InputModePreferencesViewModel](Sources/KnowTypeSettingsUI/InputModePreferencesViewModel.plan.md)
- [KnowTypeSettingsRootView](Sources/KnowTypeSettingsUI/KnowTypeSettingsRootView.plan.md)
- [ProviderProfileEditingPolicy](Sources/KnowTypeSettingsUI/ProviderProfileEditingPolicy.plan.md)
- [ProviderProfilesPresentation](Sources/KnowTypeSettingsUI/ProviderProfilesPresentation.plan.md)
- [ProviderProfilesView](Sources/KnowTypeSettingsUI/ProviderProfilesView.plan.md)
- [ProviderProfilesViewModel](Sources/KnowTypeSettingsUI/ProviderProfilesViewModel.plan.md)
- [RuntimePreferencesViewModel](Sources/KnowTypeSettingsUI/RuntimePreferencesViewModel.plan.md)
- [Settings Install Debug](Sources/KnowTypeSettingsUI/settings-install-debug.plan.md)
- [SettingsLocalization](Sources/KnowTypeSettingsUI/SettingsLocalization.plan.md)

## scripts

- [Acceptance Harness](scripts/accept-inputmethod-local.plan.md)
- [Input Method Bundle Builder](scripts/build-inputmethod-bundle.plan.md)
- [Local System Policy Profile Generator](scripts/create-local-system-policy-profile.plan.md)
- [Input Method Diagnostic Scripts](scripts/inputmethod-diagnostics.plan.md)
- [Input Method Installer](scripts/install-inputmethod.plan.md)
- [Developer Preview DMG Packager](scripts/package-dmg.plan.md)
- [Release Packager](scripts/package-release.plan.md)
- [Rime Artifact Preparer](scripts/prepare-rime-artifacts.plan.md)
- [Diagnostics Tool Shell Helper](scripts/lib/diagnostics-tool.plan.md)
- [Input Method Installation Helpers](scripts/lib/inputmethod-installation.plan.md)
- [Input Source Tool Shell Helpers And IDs](scripts/lib/inputsource-tool.plan.md)
- [Input Method Selection Repair](scripts/repair-inputmethod-selection.plan.md)
- [Input Method Rollback](scripts/rollback-inputmethod.plan.md)
- [Input Method Selector](scripts/select-inputmethod.plan.md)
- [AI Debug Log Summarizer](scripts/summarize-ai-debug-log.plan.md)
- [Input Method Script Smoke](scripts/smoke-inputmethod-install.plan.md)
- [Input Method Uninstaller](scripts/uninstall-inputmethod.plan.md)
