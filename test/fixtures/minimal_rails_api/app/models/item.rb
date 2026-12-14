class Item < ActiveRecord::Base
  validates :name, presence: true

  before_create :assign_position

  private
    def assign_position
      self.position = (Item.maximum(:position) || 0) + 1
    end
end
