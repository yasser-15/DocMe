import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/sample_data.dart';
import 'provider_card.dart';

/// Find care near you: search and specialty filters over a list of providers.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key});

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  static const _all = 'All';
  static const _categories = [
    _all,
    'Cardiology',
    'Dermatology',
    'Paediatrics',
    'Dental',
    'Ophthalmology',
    'Neurology',
  ];

  final _search = TextEditingController();
  String _category = _all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Provider> get _visible {
    final query = _search.text.trim().toLowerCase();
    return [
      for (final p in SampleData.providers)
        if ((_category == _all || p.specialty == _category) &&
            [
              p.fullName,
              p.specialty,
              p.clinic,
            ].any((field) => field?.toLowerCase().contains(query) ?? false))
          p,
    ];
  }

  void _clear() => setState(() {
    _search.clear();
    _category = _all;
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final visible = _visible;

    return DocMePage(
      maxWidth: DocMeLayout.maxContentWidth,
      children: [
        CupertinoSearchTextField(
          controller: _search,
          placeholder: 'Doctor, specialty or clinic',
          onChanged: (_) => setState(() {}),
          onSuffixTap: () => setState(_search.clear),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          prefixInsets: const EdgeInsetsDirectional.only(start: 16),
          suffixInsets: const EdgeInsetsDirectional.only(end: 16),
          borderRadius: const BorderRadius.all(Radius.circular(24)),
          backgroundColor: tokens.surface,
          itemColor: tokens.inkMuted,
          style: TextStyle(fontSize: 16, color: tokens.ink),
          placeholderStyle: TextStyle(fontSize: 16, color: tokens.inkMuted),
        ),
        const SizedBox(height: 14),
        ChoiceChips(
          options: _categories,
          selected: _category,
          onSelected: (c) => setState(() => _category = c),
        ),
        SectionHeader(
          'Near ${SampleData.locality.split(' · ').first}',
          trailing: Text(
            visible.length == 1 ? '1 result' : '${visible.length} results',
          ),
        ),
        if (visible.isEmpty)
          EmptyState(
            icon: CupertinoIcons.search,
            title: 'No matches',
            message: 'Try a different specialty or clear your search.',
            action: DocMeButton(label: 'Clear filters', onTap: _clear),
          )
        else
          AdaptiveGrid(
            minItemWidth: 300,
            children: [for (final p in visible) ProviderCard(provider: p)],
          ),
      ],
    );
  }
}
