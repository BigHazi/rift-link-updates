namespace CommunityGameHub.Rollback;

/// <summary>
/// Stores actual inputs and supplies last-known-input
/// prediction for missing remote frames.
/// </summary>
public sealed class InputTimeline
{
    private readonly Dictionary<(int Player, int Frame), FrameInput> _inputs = new();

    // Stores the latest actual frame number and its input data.
    private readonly Dictionary<int, (int Frame, byte[] Data)> _lastActual = new();

    private readonly object _gate = new();

    public void StoreActual(FrameInput input)
    {
        lock (_gate)
        {
            _inputs[(input.Player, input.Frame)] =
                input with
                {
                    Data = input.Data.ToArray(),
                    Predicted = false
                };

            if (!_lastActual.TryGetValue(input.Player, out var last) ||
                input.Frame >= last.Frame)
            {
                _lastActual[input.Player] =
                    (input.Frame, (byte[])input.Data.Clone());
            }
        }
    }

    public FrameInput GetOrPredict(int player, int frame, int inputSize)
    {
        lock (_gate)
        {
            if (_inputs.TryGetValue((player, frame), out var existing))
                return existing;

            var data = _lastActual.TryGetValue(player, out var last)
                ? (byte[])last.Data.Clone()
                : new byte[inputSize];

            var predicted = new FrameInput(player, frame, data, true);

            _inputs[(player, frame)] = predicted;

            return predicted;
        }
    }

    public bool TryGetActual(int player, int frame, out FrameInput input)
    {
        lock (_gate)
        {
            if (_inputs.TryGetValue((player, frame), out var value) &&
                !value.Predicted)
            {
                input = value;
                return true;
            }

            input = default;
            return false;
        }
    }

    public void PruneBefore(int frame)
    {
        lock (_gate)
        {
            foreach (var key in _inputs.Keys
                .Where(k => k.Frame < frame)
                .ToArray())
            {
                _inputs.Remove(key);
            }
        }
    }
}