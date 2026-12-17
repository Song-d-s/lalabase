# frozen_string_literal: true

require 'rails_helper'

# Which commit runs and since when, in each place the application runs from.
RSpec.describe Lalabase::Deployment do
  let(:root) { Pathname(Dir.mktmpdir) }

  before { allow(Rails).to receive(:root).and_return(root) }
  after { root.rmtree }

  def write(path, text)
    root.join(path).tap { |file| file.dirname.mkpath }.write(text)
  end

  it 'reads a release of Capistrano from its REVISION file' do
    write('REVISION', "abc123\n")
    write('.git/HEAD', 'fff999')
    deployed_at = Time.zone.local(2026, 12, 1, 10, 30)
    File.utime(deployed_at.to_time, deployed_at.to_time, root.join('REVISION'))

    expect(described_class.commit).to eq('abc123')
    expect(described_class.deployed_at).to eq(deployed_at)
  end

  it 'names the commit of a checkout, on a branch or without one, and no time' do
    write('.git/HEAD', "ref: refs/heads/feat/menu\n")
    write('.git/refs/heads/feat/menu', "abc123\n")
    expect(described_class.commit).to eq('abc123')

    write('.git/HEAD', "def456\n")
    expect(described_class.commit).to eq('def456')
    expect(described_class.deployed_at).to be_nil
  end

  it 'knows nothing in an image, a worktree or a checkout with packed branches' do
    expect(described_class.commit).to be_nil
    expect(described_class.deployed_at).to be_nil

    write('.git', 'gitdir: ../other')
    expect(described_class.commit).to be_nil

    root.join('.git').delete
    write('.git/HEAD', 'ref: refs/heads/main')
    expect(described_class.commit).to be_nil
  end
end
