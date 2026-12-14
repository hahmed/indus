class AccessToken < ActiveRecord::Base
  validates :token, presence: true, uniqueness: true
  validates :permission, inclusion: { in: %w[read write] }

  def allows?(method)
    %w[GET HEAD].include?(method) || permission == "write"
  end
end
