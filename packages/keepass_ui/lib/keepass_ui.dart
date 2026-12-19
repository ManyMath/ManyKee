/// Shared platform-agnostic UI for ManyKee vault browser.
library keepass_ui;

// Models
export 'src/models/entry_payload_keys.dart';
export 'src/models/vault_group.dart';
export 'src/models/vault_entry.dart';
export 'src/models/search_result.dart';
export 'src/models/storage_provider.dart';
export 'src/models/biometric_provider.dart';
export 'src/models/autofill_provider.dart';

// State
export 'src/state/vault_state.dart';
export 'src/state/clipboard_manager.dart';

// Theme
export 'src/theme/manykee_theme.dart';
export 'src/theme/spacing.dart';

// Widgets
export 'src/widgets/group_tree.dart';
export 'src/widgets/entry_list.dart';
export 'src/widgets/entry_detail.dart';
export 'src/widgets/search_bar.dart';
export 'src/widgets/copy_button.dart';
export 'src/widgets/password_field.dart';
export 'src/widgets/entry_form_dialog.dart';
export 'src/widgets/password_prompt_dialog.dart';
