import 'dart:async';

import 'package:flutter/material.dart';

import '../sharing/owner_models.dart';
import '../sharing/owner_repository.dart';

class SharedDataScreen extends StatefulWidget {
  final String? manifestFileId;
  final String? initialMessage;
  final OwnerRepository? repository;

  const SharedDataScreen({
    super.key,
    this.manifestFileId,
    this.initialMessage,
    this.repository,
  });

  @override
  State<SharedDataScreen> createState() => _SharedDataScreenState();
}

class _SharedDataScreenState extends State<SharedDataScreen> {
  late final OwnerRepository _repository =
      widget.repository ?? OwnerRepository();
  final TextEditingController _manifestController = TextEditingController();
  List<OwnerSubscription> _subscriptions = [];
  String? _message;
  bool _loading = true;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _message = widget.initialMessage;
    if (widget.manifestFileId != null) {
      _manifestController.text = widget.manifestFileId!;
    }
    _loadSubscriptions();
    final manifestFileId = widget.manifestFileId;
    if (manifestFileId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh(manifestFileId);
      });
    }
  }

  @override
  void dispose() {
    _manifestController.dispose();
    super.dispose();
  }

  Future<void> _loadSubscriptions() async {
    final subscriptions = await _repository.subscriptions();
    if (mounted) {
      setState(() {
        _subscriptions = subscriptions;
        _loading = false;
      });
    }
  }

  Future<void> _subscribe() async {
    final manifestFileId = _manifestController.text.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{10,}$').hasMatch(manifestFileId)) {
      setState(() => _message = 'Enter a valid Drive manifest file ID.');
      return;
    }
    await _refresh(manifestFileId);
    if (mounted) _manifestController.clear();
  }

  Future<void> _refresh(String manifestFileId) async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      final isExistingSubscription = widget.manifestFileId == manifestFileId &&
          await _repository.subscription(manifestFileId) != null;
      final result = await _repository.importFromManifestId(manifestFileId);
      if (mounted && result.subscription.isSharingEnded) {
        setState(
            () => _message = 'Sharing has ended. Last data is kept locally.');
      }
      if (mounted &&
          isExistingSubscription &&
          !result.subscription.isSharingEnded) {
        unawaited(Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => _SharedExpensesScreen(
              subscription: result.subscription,
              repository: _repository,
            ),
          ),
        ));
      }
    } on OwnerImportException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on Exception catch (error, stackTrace) {
      debugPrint('Could not import shared data: $error\n$stackTrace');
      if (mounted) {
        setState(
            () => _message = 'Could not load shared data. Please try again.');
      }
    } finally {
      await _loadSubscriptions();
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _remove(String manifestFileId) async {
    await _repository.remove(manifestFileId);
    await _loadSubscriptions();
  }

  String _status(OwnerSubscription subscription) {
    if (_checking) return 'Checking';
    if (subscription.isSharingEnded) return 'Sharing ended';
    if (subscription.status == 'error') {
      return subscription.datasetVersion > 0
          ? 'Offline (showing last data)'
          : 'Error';
    }
    return 'Up to date';
  }

  String _timeAgo(DateTime? value) {
    if (value == null) return 'never';
    final elapsed = DateTime.now().difference(value.toLocal());
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
    if (elapsed.inDays < 1) return '${elapsed.inHours} hr ago';
    return '${elapsed.inDays} day${elapsed.inDays == 1 ? '' : 's'} ago';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Shared expense data')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _manifestController,
                    decoration:
                        const InputDecoration(labelText: 'Manifest file ID'),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _checking ? null : _subscribe,
                  child: const Text('Add'),
                ),
              ],
            ),
            if (_checking)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!),
              ),
            if (_message != null && widget.manifestFileId != null)
              TextButton.icon(
                onPressed:
                    _checking ? null : () => _refresh(widget.manifestFileId!),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _subscriptions.isEmpty
                      ? const Center(
                          child: Text('No shared data subscriptions.'))
                      : ListView.builder(
                          itemCount: _subscriptions.length,
                          itemBuilder: (context, index) {
                            final subscription = _subscriptions[index];
                            return Card(
                              child: ListTile(
                                title: Text(
                                    'Shared dataset v${subscription.datasetVersion}'),
                                subtitle: Text(
                                  '${_status(subscription)}\nChecked ${_timeAgo(subscription.lastCheckedAt)}',
                                ),
                                isThreeLine: true,
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => _SharedExpensesScreen(
                                      subscription: subscription,
                                      repository: _repository,
                                    ),
                                  ),
                                ),
                                trailing: Wrap(
                                  spacing: 0,
                                  children: [
                                    IconButton(
                                      tooltip: 'Refresh',
                                      icon: const Icon(Icons.refresh),
                                      onPressed: _checking
                                          ? null
                                          : () => _refresh(
                                              subscription.manifestFileId),
                                    ),
                                    if (subscription.isSharingEnded)
                                      IconButton(
                                        tooltip: 'Remove local copy',
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: () => _remove(
                                            subscription.manifestFileId),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SharedExpensesScreen extends StatefulWidget {
  final OwnerSubscription subscription;
  final OwnerRepository repository;

  const _SharedExpensesScreen({
    required this.subscription,
    required this.repository,
  });

  @override
  State<_SharedExpensesScreen> createState() => _SharedExpensesScreenState();
}

class _SharedExpensesScreenState extends State<_SharedExpensesScreen> {
  late final Future<List<SharedExpense>> _expenses =
      widget.repository.expenses(widget.subscription.manifestFileId);

  String _publishedAt() {
    final value = widget.subscription.publishedAt;
    if (value == null) return 'Unknown';
    return value.toLocal().toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Shared expenses')),
      body: FutureBuilder<List<SharedExpense>>(
        future: _expenses,
        builder: (context, snapshot) {
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final expenses = snapshot.data!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  widget.subscription.isSharingEnded
                      ? 'Sharing has ended. Last updated ${_publishedAt()}.'
                      : 'Data as of ${_publishedAt()}',
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: expenses.length,
                  itemBuilder: (context, index) {
                    final expense = expenses[index];
                    return ListTile(
                      title: Text(expense.name),
                      subtitle:
                          Text('${expense.date.toLocal()} • ${expense.tag}'),
                      trailing: Text(expense.amount.toStringAsFixed(2)),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
