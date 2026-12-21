import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/saved_card.dart';
import '../theme.dart';
import '../util/i18n.dart';

/// Add, replace or remove the card kept on the phone (saved_card.dart).
Future<void> editSavedCard(BuildContext context, SavedCard card) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _CardSheet(card: card),
    );

class _CardSheet extends StatefulWidget {
  const _CardSheet({required this.card});
  final SavedCard card;

  @override
  State<_CardSheet> createState() => _CardSheetState();
}

class _CardSheetState extends State<_CardSheet> {
  final _number = TextEditingController();
  final _expiry = TextEditingController();
  final _name = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _number.dispose();
    _expiry.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final digits = _number.text.replaceAll(RegExp(r'\D'), '');
    if (!luhn(digits)) {
      return setState(
        () => _error = tr(
          'رقم الكارت مش صح، راجعه',
          'That card number isn’t right, check it',
        ),
      );
    }
    if (parseExpiry(_expiry.text) == null) {
      return setState(
        () => _error = tr(
          'اكتب التاريخ كده: 07/29',
          'Write the expiry like 07/29',
        ),
      );
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.card.save(
      number: digits,
      expiry: _expiry.text,
      name: _name.text,
    );
    if (!mounted) return;
    if (ok) return Navigator.of(context).pop();
    setState(() {
      _busy = false;
      _error = tr(
        'ما اتحفظش: لازم الموبايل يكون عليه قفل (بصمة أو رمز) وتأكده',
        'Not saved: your phone needs a lock (fingerprint or code), and you need to confirm it',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final ink = AppColors.palette.onGold;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('كارتك للدفع', 'Your card for paying'),
                style: AppText.display(20),
              ),
              const SizedBox(height: 6),
              Text(
                tr(
                  'متشال مشفّر على موبايلك بس، ومحدش غيرك يقدر يفتحه من غير بصمتك أو رمز الموبايل. مش بيتبعت لينا ولا لأي حد. الـ CVV مش بنحفظه، هتكتبه كل مرة.',
                  'Kept encrypted on your phone only, and it won’t open without your fingerprint or phone code. It’s never sent to us or anyone. We don’t keep the CVV: you type it each time.',
                ),
                style: AppText.body(13, color: AppColors.muted),
              ),
              if (card.saved) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: AppDecor.card(radius: 14),
                  child: Row(
                    children: [
                      Icon(Icons.credit_card, color: AppColors.gold),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          card.label!,
                          style: AppText.body(15, weight: FontWeight.w700),
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          await card.forget();
                          if (context.mounted) Navigator.of(context).pop();
                        },
                        child: Text(
                          tr('امسحه', 'Remove'),
                          style: AppText.body(14, color: AppColors.amber),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tr(
                    'أو حط كارت تاني مكانه:',
                    'Or put another card in its place:',
                  ),
                  style: AppText.body(13, color: AppColors.muted),
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _number,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.creditCardNumber],
                textDirection: TextDirection.ltr,
                inputFormatters: [CardNumberFormatter()],
                decoration: InputDecoration(
                  labelText: tr('رقم الكارت', 'Card number'),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _expiry,
                      keyboardType: TextInputType.number,
                      autofillHints: const [
                        AutofillHints.creditCardExpirationDate,
                      ],
                      textDirection: TextDirection.ltr,
                      inputFormatters: [ExpiryFormatter()],
                      decoration: InputDecoration(
                        labelText: tr('التاريخ', 'Expiry'),
                        hintText: 'MM/YY',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _name,
                      autofillHints: const [AutofillHints.creditCardName],
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: tr('الاسم على الكارت', 'Name on card'),
                      ),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: AppText.body(
                    13,
                    weight: FontWeight.w600,
                    color: AppColors.amber,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : _save,
                icon: Icon(Icons.fingerprint, color: ink),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.gold,
                  foregroundColor: ink,
                ),
                label: Text(
                  tr('احفظ بالبصمة', 'Save with your fingerprint'),
                  style: AppText.body(15, weight: FontWeight.w700, color: ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The expiry as MM/YY while typing: the slash comes by itself after the
/// month (a lone 2-9 is that month, 07), and only digits go in. Deleting
/// past the slash takes it away.
class ExpiryFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue next,
  ) {
    var digits = next.text.replaceAll(RegExp(r'\D'), '');
    final deleting = next.text.length < old.text.length;
    if (digits.length == 1 && int.parse(digits) > 1 && !deleting) {
      digits = '0$digits';
    }
    // A four-digit year (12/2030): keep its last two.
    if (digits.length >= 6 && digits.substring(2, 4) == '20') {
      digits = digits.substring(0, 2) + digits.substring(4, 6);
    }
    if (digits.length > 4) digits = digits.substring(0, 4);
    final String text;
    if (digits.length < 2) {
      text = digits;
    } else if (digits.length == 2) {
      // Backspace over the slash leaves the month alone.
      text = deleting && old.text.length == 3
          ? digits.substring(0, 1)
          : '$digits/';
    } else {
      text = '${digits.substring(0, 2)}/${digits.substring(2)}';
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// The card number in groups of four as it's typed, digits only (19 at most).
class CardNumberFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue next,
  ) {
    var digits = next.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 19) digits = digits.substring(0, 19);
    final text = [
      for (var i = 0; i < digits.length; i += 4)
        digits.substring(i, i + 4 > digits.length ? digits.length : i + 4),
    ].join(' ');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
