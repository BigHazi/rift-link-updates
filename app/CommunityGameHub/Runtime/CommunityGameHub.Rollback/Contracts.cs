namespace CommunityGameHub.Rollback;

public readonly record struct FrameInput(int Player, int Frame, byte[] Data, bool Predicted = false);
public readonly record struct StateSnapshot(int Frame, byte[] Data, string Checksum);

public interface IRollbackGameAdapter
{
    string GameId { get; }
    int SimulationRate { get; }
    void SetInput(int player, int frame, ReadOnlySpan<byte> input);
    void AdvanceFrame(int frame);
    byte[] CaptureState(int frame);
    void RestoreState(int frame, ReadOnlySpan<byte> state);
}

public interface INetworkTransport
{
    event Action<ReadOnlyMemory<byte>>? PacketReceived;
    void Send(ReadOnlyMemory<byte> packet);
}

public interface IFrameInputSource
{
    byte[] ReadLocalInput(int player, int frame);
}

public interface IFrameObserver
{
    void OnFrameAdvanced(int frame, bool resimulated);
    void OnRollback(int fromFrame, int toFrame);
    void OnDesync(int frame, string localChecksum, string remoteChecksum);
}
