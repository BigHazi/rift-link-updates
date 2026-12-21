namespace CommunityGameHub.SDK
{
    // Contract sketch for game-specific integrations. Runtime host is planned.
    public interface IGameAdapter
    {
        string AdapterId { get; }
        string AdapterVersion { get; }
        AdapterCapabilities GetCapabilities();
        bool Initialize(GameContext context);
        byte[] CaptureState(int frame);
        bool RestoreState(int frame, byte[] state);
        void SetInput(int player, int frame, byte[] input);
        void AdvanceFrame(int frame);
        byte[] GetStateChecksum(int frame);
        void Shutdown();
    }

    public sealed class AdapterCapabilities
    {
        public bool FrameIndexedInput { get; set; }
        public bool DeterministicFrameAdvance { get; set; }
        public bool StateCapture { get; set; }
        public bool StateRestore { get; set; }
        public bool StateChecksum { get; set; }
        public bool ExistingRollback { get; set; }
    }

    public sealed class GameContext
    {
        public string GameId { get; set; }
        public string GameExecutable { get; set; }
        public int SimulationRate { get; set; }
    }
}
