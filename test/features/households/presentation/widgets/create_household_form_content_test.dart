import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/households/presentation/widgets/create_household_form_content.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  testWidgets('a Space name can be one character', (tester) async {
    final form = GlobalKey<FormState>();
    final name = TextEditingController();
    addTearDown(name.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Form(
              key: form,
              child: CreateHouseholdFormContent(
                nameController: name,
                selectedImageUrl: null,
                selectedImageFile: null,
                onImageSelected: (_, _) {},
                isLoading: false,
              ),
            ),
          ),
        ),
      ),
    );
    for (final (text, isValid) in [('家', true), ('  ', false)]) {
      await tester.enterText(find.byType(EditableText), text);
      await tester.pump();
      expect(form.currentState!.validate(), isValid, reason: '"$text"');
    }
  });
}
