import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/links.dart';
import '../../app/not_loaded.dart';
import '../../data/order_controller.dart';

/// Every order, each with a way to call the pharmacy or cancel.
Future<void> showOrders(BuildContext context, OrderController orders) =>
    showDocMeSheet(
      context,
      title: 'Medicine orders',
      builder: (_) => ListenableBuilder(
        listenable: orders,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (!orders.isLoaded) NotLoaded(onRetry: orders.load),
            for (final order in orders.orders)
              OrderCard(
                order: order,
                now: orders.now,
                footer: _details(context, orders, order),
              ),
          ],
        ),
      ),
    );

/// What the patient said it is for, and the buttons.
Widget? _details(
  BuildContext context,
  OrderController orders,
  MedicineOrder order,
) {
  final canCall = order.status.isOpen && order.pharmacy.phone.isNotEmpty;
  final buttons = Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      if (canCall)
        DocMeButton.quiet(
          context,
          icon: CupertinoIcons.phone_fill,
          label: 'Call',
          onTap: () => openLink(context, callLink(order.pharmacy)),
        ),
      if (order.status.canCancel)
        DocMeButton.quiet(
          context,
          label: 'Cancel order',
          onTap: () => _cancel(context, orders, order),
        ),
    ],
  );
  if (order.reason.isEmpty) return buttons.children.isEmpty ? null : buttons;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Text(
        'You told the pharmacy it is for:\n${order.reason}',
        style: TextStyle(fontSize: 15, color: DocMeTokens.of(context).ink),
      ),
      if (buttons.children.isNotEmpty) buttons,
    ],
  );
}

Future<void> _cancel(
  BuildContext context,
  OrderController orders,
  MedicineOrder order,
) async {
  final sure = await confirm(
    context,
    title: 'Cancel this order?',
    message: '${order.pharmacy.name} will not prepare it.',
    action: 'Cancel order',
    keep: 'Keep it',
  );
  if (!sure) return;
  final result = await orders.cancel(order);
  if (result case Err(:final failure) when context.mounted) {
    await showNotAvailable(
      context,
      title: 'Couldn’t cancel',
      message: failure.message,
    );
  }
}

/// Where an order is, what is in it, and how far the pharmacy got.
class OrderCard extends StatelessWidget {
  const OrderCard({
    super.key,
    required this.order,
    required this.now,
    this.onTap,
    this.footer,
  });

  final MedicineOrder order;
  final DateTime now;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final muted = TextStyle(fontSize: 14, color: tokens.inkMuted);
    return ContentCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          StatusBadge(
            order.status.label,
            accent: switch (order.status) {
              OrderStatus.confirmed || OrderStatus.ready => DocMeAccent.primary,
              OrderStatus.declined => DocMeAccent.emergency,
              _ => DocMeAccent.medication,
            },
          ),
          Text(
            order.pharmacy.name,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
              color: tokens.ink,
            ),
          ),
          Text(
            order.items.isEmpty
                ? 'What is on the prescription'
                : order.items.join(', '),
            style: TextStyle(fontSize: 15, color: tokens.ink),
          ),
          if (order.pharmacyNote.isNotEmpty)
            Text(
              'From the pharmacy: ${order.pharmacyNote}',
              style: TextStyle(fontSize: 15, color: tokens.ink),
            ),
          Text(
            '${formatRecentDay(order.createdAt.toLocal(), now)}, '
            '${order.delivery ? 'delivery to ${order.address}' : 'you collect it'}',
            style: muted,
          ),
          if (footer case final footer?)
            Padding(padding: const EdgeInsets.only(top: 8), child: footer),
        ],
      ),
    );
  }
}
